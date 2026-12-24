# Проект Xcode и скелеты приложений для iPhone и часов

## 1. Что это и зачем

Это каркас двух приложений «Тренер»: для iPhone (папка `iOS/`) и для Apple Watch (папка `Watch/`). Приложение часов встроено в приложение iPhone и работает только в паре с ним (компаньон). В каркасе уже есть всё, что понадобится следующим шагам: права на HealthKit, фоновая тренировка на часах, доступ к записям через приложение «Файлы», подпись бесплатным Apple ID. Экраны пока заглушки.

Код собирается в Xcode 16.4. На устройстве проверено только то, что записано в `docs/STATUS.md`. Разделы ниже написаны до установки Xcode и объясняют, как код проверялся без него. Эти проверки остались: они быстрее сборки. Их запускает скрипт `scripts/check-apps.sh` (раздел 5). Его четвёртый этап, `scripts/typecheck-apps.sh`, проверяет типы кода через Mac Catalyst из SDK macOS (раздел 5.1): имена, сигнатуры, типы и версии API. Это не сборка: машинного кода, подписи и запуска нет.

## 2. Как устроено

### 2.1. Файлы

```
project.yml                         описание проекта для XcodeGen
Config/Signing.xcconfig             префикс bundle ID и стиль подписи (в git)
Config/Local.xcconfig.example       пример личного файла с командой подписи (в git)
Config/Local.xcconfig               личная команда подписи (НЕ в git, создаёт пользователь)
iOS/Info.plist                      ключи приложения iPhone
iOS/TrainerPhone.entitlements       права приложения iPhone
iOS/App/TrainerPhoneApp.swift       точка входа (@main)
iOS/App/RootTabView.swift           корень: анкета или вкладки «Сегодня», «Прогресс», «Программа», «Профиль»
iOS/Records/RecordsScreen.swift     «История»: записи с часов, открывается с «Прогресса» (шаги 106 и 115, docs/defense/transfer-and-records.md)
iOS/Health/HealthScreen.swift       «Здоровье» (заглушка)
iOS/Readiness/ReadinessScreen.swift подробности готовности, открываются с «Сегодня»
Watch/Info.plist                    ключи приложения часов
Watch/TrainerWatch.entitlements     права приложения часов
Watch/App/TrainerWatchApp.swift     точка входа (@main)
Watch/Workout/StartScreen.swift     «Начать тренировку» (заглушка)
scripts/check-apps.sh               проверка без Xcode, четыре этапа
scripts/check_apps_config.py        14 проверок согласованности настроек
scripts/typecheck-apps.sh           проверка типов через Mac Catalyst (этап 4 check-apps.sh)
scripts/typecheck/WatchKit.swift            замена WatchKit (его нет в SDK macOS)
scripts/typecheck/WatchShims.swift          замены API часов, недоступных в Catalyst
scripts/typecheck/WatchShimsContract.swift  контракт: сверка замен с настоящим SDK
scripts/typecheck/WatchKitContract.swift    контракт замены WatchKit
```

Папка `scripts/` в цели Xcode не входит: замены нужны только проверке, в настоящей сборке для часов эти объявления берутся из SDK watchOS.

Папки разложены под следующие шаги, чтобы каждый шаг добавлял свои файлы, а не правил общие:

| Шаг | Куда пойдут файлы |
|---|---|
| Сеанс тренировки на часах (`HKWorkoutSession`) | `Watch/Workout/` |
| Запись датчиков `deviceMotion` и пульса | `Watch/Motion/` |
| Экран подхода и подпись запаса повторений | `Watch/Set/` |
| Передача файлов через WatchConnectivity | `Watch/Transfer/`, `iOS/Transfer/` |
| Список записей на iPhone | `iOS/Records/` |
| Проверка данных HealthKit на iPhone | `iOS/Health/` |
| Индекс готовности | расчёт в `Shared/`, экран в `iOS/Readiness/` |

Пустые папки заранее не созданы: git их не хранит.

### 2.2. XcodeGen и цели

XcodeGen это программа, которая по короткому текстовому файлу `project.yml` создаёт проект Xcode `Trainer.xcodeproj`. Сам `.xcodeproj` в git не хранится (он в `.gitignore`), его создаёт команда `xcodegen generate` в корне репозитория.

Цель (target) в Xcode это одна собираемая программа со своими настройками. Целей две:

- `TrainerPhone`: `type: application`, `platform: iOS`, исходники `iOS/` и `Shared/`.
- `TrainerWatch`: `type: application`, `platform: watchOS`, исходники `Watch/` и `Shared/`.

Общая логика из `Shared/` входит в обе цели как обычные исходники, папка `SelfTest/` не входит. В `Shared/` нет `@main` и `main.swift`, иначе в приложении было бы две точки входа.

### 2.3. Как часы попадают в приложение iPhone

У `TrainerPhone` в `dependencies` записана цель `TrainerWatch`. В исходниках XcodeGen 2.48.0 (`PBXProjGenerator.swift`) зависимость, которая является приложением (`isApp`) с платформой watchOS, попадает в фазу копирования **Embed Watch Content** с путём `$(CONTENTS_FOLDER_PATH)/Watch`. Приложение-цель встраивает все свои нестатические зависимости по умолчанию (`shouldEmbed` в `XCProjExtensions.swift`), а подпись при копировании для приложения по умолчанию выключена (`codeSign: dependency.codeSign ?? !dependencyTarget.type.isExecutable`): часы подписываются своей целью. В итоге внутри iPhone-приложения лежит `TrainerPhone.app/Watch/TrainerWatch.app`. Ставится ли приложение часов на часы само при установке приложения iPhone из Xcode, не проверено; в порядке первой сборки (раздел 7) часы ставятся отдельно схемой TrainerWatch.

Две ловушки XcodeGen, которых мы избегаем:

- у часов написано `platform: watchOS`, а не `supportedDestinations`: с ним XcodeGen не создаёт Embed Watch Content (issue #1463);
- у зависимости нет своего `copy:`: своя фаза копирования заменяет Embed Watch Content (в коде: «custom copy takes precedence»).

### 2.4. Настройки и откуда они берутся

| Где | Что задаёт |
|---|---|
| `options` в `project.yml` | версия Xcode 16.4, формат проекта `xcode16_0`, минимальные iOS 17.0 и watchOS 10.0, язык `ru` |
| `settings.base` проекта | `MARKETING_VERSION = 0.1`, `CURRENT_PROJECT_VERSION = 1`, `SWIFT_VERSION = 5.0`, `SWIFT_STRICT_CONCURRENCY = complete`, `GENERATE_INFOPLIST_FILE = NO` |
| `settings.base` целей | bundle ID, путь к Info.plist и к файлу прав, у iPhone `TARGETED_DEVICE_FAMILY = 1` |
| `Config/Signing.xcconfig` | `BASE_BUNDLE_ID`, `CODE_SIGN_STYLE = Automatic`, подключение `Local.xcconfig` |
| `Config/Local.xcconfig` | только `DEVELOPMENT_TEAM` (личный, не в git) |

Bundle ID (идентификатор приложения) задаётся в одном месте: `BASE_BUNDLE_ID = io.github.mnogotveth.diploma.trainer`. У iPhone он сам, у часов `$(BASE_BUNDLE_ID).watchkitapp`. Bundle ID встроенного приложения обязан начинаться с bundle ID родителя.

Версии заданы один раз на проект, а в обоих Info.plist стоят ссылки `$(MARKETING_VERSION)` и `$(CURRENT_PROJECT_VERSION)`. Xcode при сборке подставляет вместо `$(...)` значения настроек (`INFOPLIST_EXPAND_BUILD_SETTINGS` включён по умолчанию). Так версии часов и iPhone не разойдутся, а Xcode на шаге ValidateEmbeddedBinary требует, чтобы они совпадали.

### 2.5. Ключи Info.plist и права

Info.plist это словарь с описанием приложения, который система читает при установке и запуске. Entitlements (права) это подписанный список особых возможностей, которые должны совпасть с профилем подписи.

**Права обеих целей** (`*.entitlements`), ровно один ключ:

| Ключ | Значение | Зачем | Источник |
|---|---|---|---|
| `com.apple.developer.healthkit` | `true` | доступ к HealthKit: пульс, вариабельность, сон, сохранение тренировки | документация ключа; доступен бесплатному аккаунту (`signing-free-account.md`, раздел 1) |

**Info.plist iPhone:**

| Ключ | Значение | Зачем |
|---|---|---|
| 9 ключей `CFBundle*` | `$(...)` из настроек, имя `Тренер`, тип `APPL` | стандартное описание приложения; версии и идентификатор не вписаны руками |
| `LSRequiresIPhoneOS` | `true` | приложение для iOS |
| `UIApplicationSceneManifest` | одно окно | приложению не нужны несколько окон |
| `UILaunchScreen` | пустой словарь | экран запуска без storyboard; Apple требует экран запуска у каждого приложения iOS |
| `UISupportedInterfaceOrientations` | только портрет | экраны рассчитаны на вертикальный телефон |
| `UIFileSharingEnabled` | `true` | папка `Documents` приложения видна в Finder и «Файлах» |
| `LSSupportsOpeningDocumentsInPlace` | `true` | вместе с предыдущим: записи тренировок видны в приложении «Файлы» |
| `NSHealthShareUsageDescription` | «Приложение читает из «Здоровья» пульс покоя, вариабельность пульса, межударные интервалы и сон, чтобы оценить вашу готовность к тренировке.» | текст в окне запроса прав на чтение HealthKit; по документации ключ обязателен, если приложение читает данные о здоровье |

**Info.plist часов:**

| Ключ | Значение | Зачем |
|---|---|---|
| 9 ключей `CFBundle*` | как у iPhone, имя `Тренер` | стандартное описание |
| `WKApplication` | `true` | приложение часов одной целью (watchOS 7+) |
| `WKCompanionAppBundleIdentifier` | `$(BASE_BUNDLE_ID)` | bundle ID приложения iPhone, с которым связаны часы |
| `WKRunsIndependentlyOfCompanionApp` | `false` | ставится только вместе с приложением iPhone |
| `WKBackgroundModes` | `[workout-processing]` | сеанс тренировки продолжает работать, когда рука опущена и экран погас |
| `NSHealthShareUsageDescription` | «Во время тренировки приложение читает пульс, чтобы подсказать, когда вы восстановились для следующего подхода.» | чтение пульса для таймера отдыха |
| `NSHealthUpdateUsageDescription` | «Приложение сохраняет проведённую силовую тренировку в «Здоровье».» | `HKLiveWorkoutBuilder` сохраняет тренировку, это запись в HealthKit |
| `NSMotionUsageDescription` | «Приложение использует датчики движения часов, чтобы считать повторения в подходе.» | см. ниже |

`WKWatchKitApp` (ключ старой схемы с расширением WatchKit) не добавлен.

**Ловушка `WKBackgroundModes`.** Это ключ Info.plist, а не право в профиле подписи. Так ответил инженер Apple на форуме (тема 786958). Если ключ по ошибке попадает в файл прав, Xcode пишет, что в профиле нет такого права, и подпись не проходит. Скрипт проверки ловит именно эту ошибку (мутация М4 в разделе 5).

**Почему нет `com.apple.developer.healthkit.access`.** Это право нужно только для особо чувствительных данных (клинические записи), а на часах клинических записей вообще нет. Пустой массив `healthkit.access`, который Xcode иногда добавляет сам, на форуме Apple связан с ошибками подписи и выгрузки (тема 671352).

**Почему на iPhone нет `NSHealthUpdateUsageDescription`.** Приложение iPhone по плану ничего не пишет в «Здоровье». Ключ без нужды означает лишнее обещание в окне разрешения. Если на часах при запросе прав появится просьба открыть iPhone, ключ добавим.

**`NSMotionUsageDescription` на часах.** По документации Apple ключ обязателен для `CMSensorRecorder`, `CMPedometer`, `CMMotionActivityManager` и `CMMovementDisorderManager`. `CMMotionManager`, через который мы читаем `deviceMotion`, в этом списке нет. Ключ всё равно стоит: он безвреден и нужен, если понадобится запасной путь через `CMSensorRecorder` (`apple-platform.md`, раздел 3).

### 2.6. Подпись бесплатным Apple ID

Подпись нужна, чтобы iPhone и часы согласились запустить приложение. Бесплатный Apple ID в Xcode называется **Personal Team**. Его хватает для всех возможностей проекта: HealthKit и фоновые режимы бесплатному аккаунту доступны и на iOS, и на watchOS (`signing-free-account.md`, раздел 1).

`CODE_SIGN_STYLE = Automatic`: Xcode сам регистрирует App ID, устройства и создаёт профили.

Команда подписи (`DEVELOPMENT_TEAM`, Team ID из 10 символов) у каждого своя, поэтому в git её нет. `Config/Signing.xcconfig` в конце подключает личный файл строкой `#include? "Local.xcconfig"`. По справке Xcode путь считается от текущего файла, а знак `?` подавляет предупреждение, если файла нет. Пример лежит в `Config/Local.xcconfig.example`, сам `Config/Local.xcconfig` записан в `.gitignore`.

Почему команда не в `project.yml` и не выбирается мышкой в Xcode. Если выбрать команду в окне Signing & Capabilities, Xcode запишет `DEVELOPMENT_TEAM` в `project.pbxproj`, а следующий `xcodegen generate` создаст этот файл заново и команду сотрёт. Порядок приоритета настроек в Xcode (от сильного к слабому): настройки цели в проекте, xcconfig цели, настройки проекта, xcconfig проекта, значения системы. Наш xcconfig подключён на уровне проекта, то есть он самый слабый из наших источников. Поэтому `DEVELOPMENT_TEAM` из него работает, только пока ни `project.yml`, ни шаблоны XcodeGen эту настройку выше не задают. Шаблоны XcodeGen 2.48.0 её не задают (папка `SettingPresets`), а `project.yml` проверяет скрипт (проверка К7).

**Лимиты бесплатного аккаунта** (`signing-free-account.md`, раздел 2):

| Лимит | Значение | Сколько нужно нам |
|---|---|---|
| App ID | 10 на 7 дней | 2 (iPhone и часы одной целью) |
| Устройства | 3, регистрация на 7 дней | 2 (iPhone и часы) |
| Приложения на одно устройство | 3 | 1 пара; другие приложения этого Apple ID лучше удалить |
| Срок профиля | 7 дней | раз в неделю переустанавливать |

**Еженедельная переустановка.** Через 7 дней профиль истекает, и приложения перестают запускаться. Поэтому раз в 6 дней, не дожидаясь 7-го: подключить iPhone кабелем, разблокировать iPhone и часы, в Xcode запустить схему TrainerPhone на iPhone, затем схему TrainerWatch на часах. Ставить **поверх** старой версии и не удалять приложение перед этим: удаление стирает его данные. Записи тренировок лучше сразу передавать на iPhone и регулярно копировать через «Файлы».

## 3. Почему так

### 3.1. XcodeGen, а не готовый `.xcodeproj`

| Вариант | Плюсы | Минусы |
|---|---|---|
| `.xcodeproj` в git | привычно | без Xcode его не создать; `project.pbxproj` нечитаем, конфликты при слиянии веток |
| Tuist | мощный | манифесты на Swift, лишняя сложность для двух целей |
| **XcodeGen** | короткий читаемый YAML, проект одной командой, все решения видны в одном файле | ещё один инструмент; после добавления файлов повторять `xcodegen generate` |

Для защиты важно, что вся конфигурация читается в одном файле и её можно проверить скриптом без Xcode.

### 3.2. Часы одной целью

С Xcode 14 приложение часов можно собирать одной целью вместо пары «WatchKit App плюс WatchKit Extension»; такие приложения ставятся на watchOS 7 и новее (Xcode 14 Release Notes). Наши часы на watchOS 10, так что подходит. Главная выгода для нас: 2 App ID вместо 3 при лимите 10 за 7 дней. И проще структура: один Info.plist, одни права.

### 3.3. Свои файлы Info.plist и прав, а не генерация

| Вариант | Чем плох |
|---|---|
| `info:` и `entitlements:` в `project.yml` | XcodeGen перезаписывает файлы при каждой генерации, правки из Xcode молча теряются |
| `GENERATE_INFOPLIST_FILE = YES` и `INFOPLIST_KEY_*` | не все ключи так задаются (например, `WKBackgroundModes`), ключи расползаются по двум местам |
| **Свои файлы в git** | один источник правды, проверяются `plutil` и скриптом, XcodeGen их не трогает |

Цена: девять стандартных ключей `CFBundle*` написаны руками. XcodeGen не кладёт `Info.plist` ни в одну фазу сборки: в `PBXProjGenerator.swift` функция `generateTarget` (строки 700-706) берёт пути `Info.plist` из `getInfoPlists(for:)` (строка 1573 и далее: сначала настройка `INFOPLIST_FILE`, потом `info.path`) и передаёт их в `getAllSourceFiles` с фазой `.none`. У `.entitlements` фазы нет (`FileType.swift`). Поэтому файлы лежат прямо в `iOS/` и `Watch/` и видны в навигаторе Xcode.

### 3.4. Swift 5 со строгой проверкой гонок, а не Swift 6

Режим языка Swift 6 включает полную проверку гонок данных (data races, одновременный доступ к одним данным из разных потоков) и считает её замечания **ошибками**. Настройка `SWIFT_STRICT_CONCURRENCY = complete` в режиме Swift 5 включает ту же полную проверку, но выдаёт **предупреждения** (справочник настроек Xcode: «Enables strict concurrency checking to produce warnings for possible data races. This is always ‘complete’ when in the Swift 6 language mode and produces errors instead of warnings.»).

Почему так для приложений: их код пишется без компилятора и SDK, первые сборки будут сразу на устройствах. Делегаты HealthKit и WatchConnectivity вызываются на чужих очередях, и в Swift 6 любая неточность с изоляцией остановит сборку. С `complete` те же замечания видны как предупреждения, а сборка доходит до часов. Общий код `Shared/` при этом проверен самотестом в строгом Swift 6.

Когда переходим на Swift 6: после первой успешной сборки в Xcode 16.4 и разбора всех предупреждений о гонках. Это отдельный шаг.

### 3.5. Прочие решения

- `options.xcodeVersion: "16.4"`: Xcode 16.4 не будет предлагать «обновить настройки проекта».
- `options.projectFormat: xcode16_0` явно. Сейчас это и так значение по умолчанию, но XcodeGen уже умеет форматы Xcode 26.3 и 27; если новая версия сменит умолчание, Xcode 16.4 проект не откроет.
- Минимальные версии один раз в `options.deploymentTarget`, у целей своих нет. Все версии в YAML в кавычках: без них YAML прочитает `10.10` как число `10.1`.
- `developmentLanguage: ru`: язык разработки русский. Ожидаем, что и системные кнопки будут по-русски (наш вывод, проверить на устройстве).
- Только iPhone (`TARGETED_DEVICE_FAMILY = 1`), портрет.
- В коде только API, которые есть в iOS 17 и watchOS 10: вкладки через `.tabItem` (iOS 13, watchOS 7), а не `Tab` (iOS 18, watchOS 11); заглушки на `ContentUnavailableView` (iOS 17, watchOS 10) и `NavigationStack` (iOS 16, watchOS 9). Более новые API в следующих шагах только через `if #available`.

## 4. Параметры

| Параметр | Значение | Откуда |
|---|---|---|
| Имя проекта | `Trainer` | постановка 102 |
| Цели | `TrainerPhone`, `TrainerWatch` | постановка 102 (латиница) |
| Имя под значком | `Тренер` | постановка 102 |
| `BASE_BUNDLE_ID` | `io.github.mnogotveth.diploma.trainer` | постановка 102; подтвердить пользователю до первой сборки |
| Bundle ID часов | `$(BASE_BUNDLE_ID).watchkitapp` | правило префикса родителя |
| Минимальная iOS | 17.0 | требование проекта |
| Минимальная watchOS | 10.0 | требование проекта; часы SE 1 обновляются максимум до 10.6.2 (`apple-platform.md`, раздел 1) |
| Xcode | 16.4 (SDK iOS 18.5, watchOS 11.5) | требование проекта, `apple-platform.md`, раздел 6 |
| XcodeGen | 2.48.0 или новее | версия, по исходникам которой проверено встраивание часов |
| `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` | `0.1` / `1` | постановка 102 |
| `SWIFT_VERSION` | `5.0` | раздел 3.4 |
| `SWIFT_STRICT_CONCURRENCY` | `complete` | раздел 3.4 |
| `CODE_SIGN_STYLE` | `Automatic` | раздел 2.6 |
| Срок бесплатного профиля | 7 дней, переустановка раз в 6 дней | `signing-free-account.md`, раздел 2 |
| Проверка типов без Xcode | цель `arm64-apple-ios17.0-macabi`, SDK macOS 15.5 (Mac Catalyst 18.5), Swift 5 + `complete`, `-D DEBUG` | раздел 5.1, `typecheck-without-xcode.md` |
| Ожиданий «unavailable» в контракте замен | 17 | вывод `typecheck-apps.sh` |

## 5. Как проверено

`SelfTest/` в шагах 102 и 103 не менялся: новой логики в `Shared/` нет. Проверка: `scripts/check-apps.sh`. Он выполняет все четыре этапа, даже если первый упал, и выходит с кодом 1, если упал хоть один:

1. `swiftc -parse` по всем `.swift` в `iOS/` и `Watch/`: только синтаксис.
2. `plutil -lint` по всем `.plist` и `.entitlements` в `iOS/` и `Watch/`.
3. `python3 -B scripts/check_apps_config.py`: 14 проверок согласованности.
4. `scripts/typecheck-apps.sh`: типы через Mac Catalyst (раздел 5.1).

| № | Что проверяет | Какую ошибку ловит |
|---|---|---|
| К1 | `project.yml` читается, есть `name`, `options`, `targets` | битый YAML |
| К2 | Xcode 16.4, формат `xcode16_0`, XcodeGen 2.48.0, язык `ru`, iOS 17.0 и watchOS 10.0 строками | смена минимальных версий или языка, версия без кавычек |
| К3 | ровно две цели нужных типов и платформ, без своих минимальных версий | старая схема `application.watchapp2`, `supportedDestinations` |
| К4 | iPhone зависит от часов, нет `embed: false` и `copy` | часы не встроены или не в Embed Watch Content |
| К5 | исходники `iOS`+`Shared` и `Watch`+`Shared`, папки есть, в `Shared/` только `.swift` | `SelfTest/` в приложении, ресурсы из `Shared/` |
| К6 | в `settings` только `base`/`configs`/`groups`; bundle ID, пути Info.plist и прав, файлы есть | bundle ID часов без префикса, молча проигнорированные настройки |
| К7 | нет `DEVELOPMENT_TEAM` (и атрибута `DevelopmentTeam`) нигде в `project.yml` | команда в git, перекрытие `Local.xcconfig` |
| К8 | версии, режим Swift и `GENERATE_INFOPLIST_FILE = "NO"` один раз на проект, цели их не переопределяют | разные версии часов и iPhone; Xcode генерирует свой Info.plist; `NO` без кавычек (YAML читает его как `false`) |
| К9 | `configFiles`, `BASE_BUNDLE_ID`, `CODE_SIGN_STYLE`, строка `#include?`, пример `Local.xcconfig`, строка в `.gitignore` | личный Team ID в git, предупреждение при отсутствии файла |
| К10 | Info.plist часов: `WKApplication`, компаньон, `workout-processing`, три текста по-русски | фоновый режим не в Info.plist |
| К11 | Info.plist iPhone: текст «Здоровья», «Файлы», экран запуска | нет экрана запуска, записи не видны в «Файлах» |
| К12 | `CFBundle*` в обоих Info.plist ссылаются на настройки сборки | версия или идентификатор вписаны руками |
| К13 | права обеих целей ровно `{healthkit: true}` (именно `true`, не число 1) | `WKBackgroundModes` в правах, `healthkit.access` |
| К14 | по одному `@main` в `iOS/` и `Watch/`, ни одного в `Shared/`, нет `main.swift` | две точки входа |

**Чистое дерево** (реальный вывод на копии коммита `16a053b` со скриптами шага 103, итоговые строки этапов; в `Shared/` 17 файлов этапа 1, в `iOS/` 12 файлов вместе с экраном проверки HealthKit шага 104):

```
Синтаксис Swift: 14 файлов
Plist: 4 файла
Проверок: 14, с ошибками: 0
== 4. Проверка типов (typecheck-apps.sh) ==
iPhone: 29 файлов, ошибок нет, предупреждений 0
Сверка замен: 18 ожиданий «unavailable» совпали с SDK, контракты собираются с заменами
Часы: 19 файлов (+1 замена), ошибок нет, предупреждений 0
typecheck-apps: ошибок нет, предупреждений в коде приложений: 0
check-apps: ошибок нет
```

На прошлых кругах проверки тот же вывод был на коммитах `b9d2ed0` (iPhone 6 файлов, часы 3), `e8e49ee` (iPhone 20, часы 17) и `159100c` (iPhone 27, часы 17).

Код выхода 0. Скрипты работают из любой папки (сами переходят в корень) и ничего не пишут в репозиторий: `git status --porcelain` до и после прогона на рабочей папке одинаковый.

**Мутационная проверка.** Каждая мутация вносилась в свою копию проекта во временной папке (`mktemp -d`), затем запускалась копия скрипта. Реальные результаты:

| № | Мутация | Код выхода | Что упало |
|---|---|---|---|
| контроль | нетронутая копия | 0 | ничего |
| М1 | удалена закрывающая `}` в `RootTabView.swift` | 1 | `swiftc -parse` и этап 4 (типы iPhone: `expected '}' in struct`) |
| М2 | `targets:` заменено на `targets: [` | 1 | К1-К9 (без трассировки, остальные пишут «не прочитан (см. К1)») |
| М3 | удалён последний `</dict>` в Info.plist часов | 1 | `plutil -lint`, К10, К12 |
| М4 | `WKBackgroundModes` перенесён в права часов | 1 | К10, К13 |
| М5 | `watchOS: "11.0"` | 1 | К2 |
| М6 | bundle ID часов `io.example.watch` | 1 | К6 |
| М7 | удалены `dependencies` у iPhone | 1 | К4 |
| М8 | `DEVELOPMENT_TEAM` в настройках iPhone | 1 | К7 |
| М9 | второй файл с `@main` в `Watch/` | 1 | К14 и этап 4 (часы: `'main' attribute can only apply to one type in a module`) |
| М10 | `#include?` заменено на `#include` | 1 | К9 |
| М11 | в права iPhone добавлен `healthkit.access` | 1 | К13 |
| М12 | `type: application.watchapp2` у часов | 1 | К3 |
| М13 | `SelfTest` в исходниках часов | 1 | К5 |
| М14 | `MARKETING_VERSION: "0.2"` у часов | 1 | К8 |
| М15 | удалён `UILaunchScreen` | 1 | К11 |
| М16 | в Info.plist часов `CFBundleVersion = 1` вместо `$(CURRENT_PROJECT_VERSION)` | 1 | К12 |
| М17 | `developmentLanguage: en` вместо `ru` | 1 | К2 (`options.developmentLanguage = 'en', ожидалась строка 'ru'`) |
| М18 | удалена строка `developmentLanguage: ru` | 1 | К2 (`= None`) |
| М19 | `GENERATE_INFOPLIST_FILE: "YES"` у проекта | 1 | К8 (`= 'YES', ожидалась строка 'NO'`) |
| М19б | `GENERATE_INFOPLIST_FILE: NO` без кавычек | 1 | К8 (`= False (логическое значение), писать в кавычках`) |
| М20 | `GENERATE_INFOPLIST_FILE: "YES"` в `settings.base` цели `TrainerWatch` | 1 | К8 (`TrainerWatch переопределяет ['GENERATE_INFOPLIST_FILE'] (эти настройки задаются один раз на проект)`) |

Все 21 мутация дали код 1 и уронили названную проверку; чистая копия дала 0. М1-М16 проверены в шаге 102, в шаге 103 повторены М1 и М9 (теперь их ловит и этап 4) и добавлены М17-М20 с М19б. В последнем круге шага 103 М1, М9, М17-М20 и М19б заново прогнаны на копии `16a053b` с теми же результатами.

Дополнительно проверены крайние случаи (тоже в копиях): нет `project.yml`; нет Info.plist часов; `sources` строкой; `WKBackgroundModes` строкой, а не списком; HealthKit как число `1`; версии без кавычек; атрибут `DevelopmentTeam`; посторонний файл в `Shared/`; `main.swift` в `Shared/`; `DEVELOPMENT_TEAM` в `Signing.xcconfig`; нет строки в `.gitignore`; `embed: false`; простой ключ рядом с `base`; нет папок `iOS/` и файлов в `Watch/`; запуск без PyYAML. Во всех 15 случаях скрипт выходит с кодом 1, сообщение называет причину, трассировок Python нет.

Вручную просмотрено: в `.swift` нет API новее iOS 17 и watchOS 10; тексты интерфейса и разрешений по-русски, имена в коде по-английски.

### 5.1. Проверка типов без Xcode

**Что это и зачем.** `swiftc -parse` видит только синтаксис. А следующие шаги пишут код с HealthKit, Core Motion и WatchConnectivity, где легко ошибиться в имени метода или в числе параметров обработчика. Без проверки типов такая ошибка всплыла бы только при первой сборке в Xcode, когда кода уже много. Скрипт `scripts/typecheck-apps.sh` проверяет типы кода iPhone (`iOS/` + `Shared/`) и часов (`Watch/` + `Shared/`) без Xcode. Подробности и все опыты: `docs/research/typecheck-without-xcode.md`.

**Mac Catalyst.** Это способ запускать приложения для iPad на Mac. Его библиотеки лежат прямо в SDK macOS, который есть в Command Line Tools: UIKit, SwiftUI, WatchConnectivity и др. в папке `System/iOSSupport`, а общие с macOS (HealthKit, Core Motion) в обычной папке библиотек. Компилятор собирает для Catalyst код как для iOS с особой целью `arm64-apple-ios17.0-macabi` (`macabi` значит «ABI Mac»). Почему этому можно доверять для кода iPhone:

- версии Catalyst совпадают с версиями iOS: в `SDKSettings.json` macOS 15.5 = Catalyst 18.5, а Xcode 16.4 собирает с SDK iOS 18.5;
- Swift считает доступность в Catalyst унаследованной от iOS, если для Catalyst не указано отдельно (функция `inheritsAvailabilityFromPlatform` в исходниках компилятора);
- поиск по заголовкам HealthKit, CoreMotion, WatchConnectivity и UIKit не нашёл ни одного API с версией iOS не выше 17.0 и версией Catalyst выше 17.0;
- опыты: API из iOS 18 без `if #available` даёт ошибку `'stateOfMindType()' is only available in Mac Catalyst 18.0 or newer`, а внутри `if #available(iOS 18.0, *)` проходит; неверное число параметров обработчика `HKHeartbeatSeriesQuery` и неверный тип результата `transferFile` ловятся.

Команда (для часов то же с `-module-name TrainerWatch` и заменами):

```
swiftc -emit-sil -wmo -o /dev/null -parse-as-library \
  -target arm64-apple-ios17.0-macabi -sdk "$SDK" \
  -Fsystem "$SDK/System/iOSSupport/System/Library/Frameworks" \
  -I "$SDK/System/iOSSupport/usr/lib/swift" \
  -swift-version 5 -strict-concurrency=complete -D DEBUG \
  -diagnostic-style llvm -module-name TrainerPhone <файлы>
```

| Флаг | Зачем |
|---|---|
| `-emit-sil -wmo -o /dev/null` | проверить типы и затем построить SIL (промежуточный язык компилятора) с обязательными проверками; сам SIL не сохраняется |
| `-parse-as-library` | все файлы как библиотека, иначе одиночный файл разбирается как скрипт с другими правилами |
| `-target arm64-apple-ios17.0-macabi` | Catalyst с минимальной версией 17.0, как iOS у проекта |
| `-Fsystem ...`, `-I ...` (`iOSSupport`) | библиотеки Catalyst; без них SwiftUI не находит `View` |
| `-swift-version 5 -strict-concurrency=complete` | как настройки целей (раздел 3.4) |
| `-D DEBUG` | конфигурация Debug, как при установке на устройства |
| `-diagnostic-style llvm` | ошибка одной строкой `путь:строка:столбец: error: текст`, её легко посчитать |

**Почему `-emit-sil`, а не просто `-typecheck`.** Часть ошибок компилятор находит уже после проверки типов, когда строит SIL: переменная читается до присваивания, в функции нет `return`, два `@main` в одном модуле, одновременный доступ к одной переменной. Там же появляются предупреждения о передаче несендабельных значений между потоками. Опыт: файл с четырьмя такими ошибками `-typecheck` пропускает молча, а `-emit-sil` находит все. Xcode делает эти проверки при любой сборке, поэтому скрипт тоже. Это всё ещё не сборка: машинного кода, линковки и подписи нет.

**Этапы скрипта.** Выполняются все, даже если ранний упал.

| Этап | Что делает |
|---|---|
| 0. Правила кода | поиск текста, то, чего Catalyst не заметит: П1 `targetEnvironment(macCatalyst)` в любом коде; П2 `os(watchOS)` в `Watch/`; П3 `import UIKit`/`AppKit` в `Watch/`; П4 любой `import`, кроме `Foundation`, в `Shared/`; П5 члены `WCSession` только для iPhone (`isPaired`, `isWatchAppInstalled` и ещё 5) в `Watch/`; П6 имена `UI...` в `Watch/`, кроме `UIColor`, `UIImage`, `UIFont`; П7 проверка версии в `Watch/`, где названа только одна из платформ iOS и watchOS |
| 1. iPhone | `iOS/` + `Shared/`, модуль `TrainerPhone` |
| 2. Замены | собрать модуль-заменитель WatchKit и `WatchShims.swift` без предупреждений |
| 3. Сверка замен | контракт против настоящего SDK и против замен (ниже) |
| 4. Часы | `Watch/` + `Shared/` + `WatchShims.swift` + модуль WatchKit, модуль `TrainerWatch` |

Коды выхода: 0 ошибок нет, 1 есть ошибки, 2 проверку нельзя выполнить (нет `swiftc` или SDK с Catalyst, неизвестный параметр).

**Часы и замены.** SDK watchOS без Xcode нет. Код часов проверяется тем же Catalyst, но часть нужных часам API в Catalyst отсутствует или помечена «недоступно»: сеанс тренировки (`HKWorkoutSession(healthStore:configuration:)`, `associatedWorkoutBuilder()`, `HKLiveWorkoutBuilder`, `HKLiveWorkoutDataSource`), колёсико (`digitalCrownRotation`), а модуля WatchKit (заряд батареи `WKInterfaceDevice`) нет совсем. Для них в `scripts/typecheck/` лежат **замены** (shim): свои объявления с теми же сигнатурами, что в SDK. Тела у них `fatalError`, код никогда не запускается. Замены работают по двум правилам компилятора: свой тип верхнего уровня заслоняет одноимённый импортированный, а из двух одинаковых членов компилятор выбирает доступный, а не помеченный недоступным.

**Почему замены не прячут ошибки.** Это главное. Если в замене ошибиться (например, `elapsedTime` типа `Int` вместо `TimeInterval`), проверка часов пропустит неверный код. Поэтому есть **контракт** `WatchShimsContract.swift`: файл, который пользуется каждым объявлением замен, и скрипт компилирует его дважды.

- *Проход А:* контракт против настоящего SDK, без замен, в режиме компилятора `-verify`. Символы часов в Catalyst недоступны, поэтому на строках с ними компилятор пишет «is unavailable». Каждая такая ошибка заранее записана в конце строки, например:

  ```swift
  let source = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration) // expected-error {{is unavailable in Mac Catalyst}}
  ```

  В режиме `-verify` компилятор требует, чтобы его сообщения совпали с такими ожиданиями в точности. Если метка аргумента не та (`configuration:` вместо `workoutConfiguration:`), появится лишняя ошибка, и проход упадёт. Значит, кроме «недоступно», весь текст контракта сходится с настоящим SDK.
- *Проход Б:* тот же контракт вместе с заменами, должен пройти без ошибок и предупреждений.

Один и тот же текст сходится и с SDK, и с заменами, значит, замены повторяют SDK во всём, что использует контракт. Свойства контракт читает через функцию `requireExactType(&значение, Тип.self)`: у параметра `inout` компилятор не делает неявных преобразований, поэтому тип должен совпасть точно. Обычная аннотация `let s: HKWorkoutSession? = builder.workoutSession` прошла бы и для обязательного свойства (опыт подтвердил).

Обязательные методы протокола `HKLiveWorkoutBuilderDelegate` контракт вызывает через значение самого протокола (`let anyDelegate: any HKLiveWorkoutBuilderDelegate = delegate`, затем `anyDelegate.workoutBuilderDidCollectEvent(builder)`). Одного класса, который эти методы реализует, мало: если из замены протокола убрать требование, лишний метод класса никому не мешает, и код часов, где делегат забыл обязательный метод, прошёл бы проверку. Вызов через протокол компилируется, только если метод в протоколе объявлен (мутация Д13).

**Сторож полноты.** Проходы А и Б сверяют только то, чем контракт пользуется. Член, добавленный в замену без строки в контракте (например, свойство `lapCount`, которого в SDK нет), прошёл бы оба прохода. Поэтому скрипт выписывает из каждого файла замен имена объявлений (типы, члены, случаи перечислений, метки параметров) и требует, чтобы каждое имя было в коде контракта: сейчас 32 имени в `WatchShims.swift` и 10 в `WatchKit.swift`. Сторож сверяет имена, а не сигнатуры целиком: новая перегрузка, все метки которой уже есть в контракте, пройдёт (мутация Д23).

**Сторож ожиданий.** `-verify` принял бы и ожидание `{{cannot convert}}`, и тогда настоящее расхождение с SDK было бы записано как «так и надо». Поэтому скрипт до прохода А проверяет текст контракта: разрешены только ожидания «is unavailable in Mac Catalyst» и «is unavailable in iOS» (с числом, но без `*`, который в `-verify` значит «ноль или больше»).

**WatchKit** сверить с SDK нельзя: его нет. Его контракт `WatchKitContract.swift` ловит только случайную порчу замены, а правильность сигнатур держится на ссылках на документацию Apple у каждого объявления. Ещё он закрепляет, что перечисление `WKInterfaceDeviceBatteryState` ведёт себя как настоящее из Objective-C: `switch` без `@unknown default` даёт предупреждение. Для этого модуль собирается с `-enable-library-evolution`, а контракт проверяется в режиме `-verify` с одним ожидаемым предупреждением.

**Чего проверка часов не видит.** Она проверяет код часов как код для iOS, поэтому:

- API, которые есть в iOS, но нет на watchOS, она пропустит. Только в SwiftUI таких пометок 1054 (например, `fileImporter`, `EditButton`, `TextEditor`), в SwiftUICore ещё 55, плюс члены `WCSession` только для iPhone и большая часть UIKit. Часть этого закрыта правилами этапа 0, остальное увидит только сборка в Xcode;
- UIKit на часах урезан: по документации Apple `UIColor`, `UIImage`, `UIFont` там есть, а `UIDevice`, `UIApplication`, `UIScreen` нет. В Catalyst UIKit полный и виден даже без `import UIKit`: опыт, файл часов с одним `import SwiftUI` и `UIDevice.current.batteryLevel` проходит этап 4. Это вероятная ошибка для будущего шага с зарядом батареи (на часах нужен `WKInterfaceDevice`). Поэтому одного запрета `import UIKit` (П3) мало, и правило П6 запрещает в коде часов любые имена `UI...`, кроме трёх разрешённых (мутации Д14, Д15, Д15б: `UIDevice`, `UIApplication` и мост SwiftUI `UIViewRepresentable`). Члены разрешённых типов П6 не проверяет: `UIColor.systemBackground` на часах нет, а правило его пропустит;
- доступность проверяется по iOS 17, а не по watchOS 10 (обычно API приходят парами, но это не гарантия). При проверке через Catalyst действует только условие для iOS, а на часах только условие для watchOS. Опыты с `HKSampleType.stateOfMindType()` (iOS 18, watchOS 11) в коде часов: `if #available(watchOS 11.0, *)` даёт ложную ошибку `is only available in Mac Catalyst 18.0 or newer` (то же с `@available(watchOS 11.0, *)` у функции), а `if #available(iOS 18.0, *)` проходит, хотя на часах условие всегда истинно и сборка в Xcode должна упасть. Правило: в коде часов называть обе платформы, `if #available(iOS 18.0, watchOS 11.0, *)`, тогда правильно в обоих местах. Его проверяет П7 (мутации Д17-Д19);
- замена WatchKit сверена только с документацией, причём с текущей, а не с SDK watchOS 11.5;
- в Catalyst `#if os(iOS)` истинно: блок проверяется, а ветка `#else` после него выбрасывается, хотя на часах компилируется именно она. Правило для будущего шага WatchConnectivity: методы `sessionDidBecomeInactive` и `sessionDidDeactivate` в коде часов писать внутри `#if os(iOS)` без `#else` (в Catalyst они обязательны, на watchOS их нет).

Для кода iPhone расхождений почти нет: ложные ошибки дали бы API с пометкой «недоступно в Mac Catalyst» (в UIKit 102 такие строки, например `UIFontDescriptor.matrix`), а ложный пропуск дали бы API только для Mac. Проекту ни те, ни другие не нужны.

**Предупреждения.** В режиме Swift 5 с `SWIFT_STRICT_CONCURRENCY = complete` замечания о гонках данных это предупреждения, а не ошибки, так же как в Xcode (раздел 3.4). Поэтому скрипт печатает их, считает и не падает. Флаг `--warnings-as-errors` делает код выхода 1, если предупреждений больше нуля. В заменах и контрактах предупреждения всегда ошибка.

**Время.** Первый запуск строит кэш модулей SDK: опыт с пустым кэшем дал 71,7 с на этап iPhone и 221 МБ кэша в системной временной папке (вне репозитория). Дальше весь скрипт идёт 5,4-6,2 с. Свои временные файлы, в том числе пустые папки `TemporaryDirectory.*`, которые драйвер `swiftc` заводит при каждом вызове, скрипт держит в своей временной папке (`export TMPDIR`) и удаляет при выходе.

**Результаты.** Чистая копия (коммит `16a053b` и скрипты шага 103), реальный вывод `typecheck-apps.sh`:

```
SDK: /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk (macOS 15.5, Mac Catalyst 18.5), цель arm64-apple-ios17.0-macabi, Swift 5 + strict-concurrency=complete
== 0. Правила кода (то, чего проверка через Catalyst не заметит) ==
Правила кода: нарушений нет
== 1. Типы iPhone: iOS/ + Shared/ (модуль TrainerPhone) ==
iPhone: 29 файлов, ошибок нет, предупреждений 0
== 2. Замены для часов (scripts/typecheck) ==
Замены: модуль WatchKit и WatchShims.swift собираются без предупреждений
== 3. Сверка замен с SDK (контракты) ==
Проход А: 18 ожиданий «unavailable» совпали с SDK, других ошибок и предупреждений нет
Проход Б: контракт собирается с заменами без ошибок и предупреждений
Контракт WatchKit: собирается с модулем-заменителем, диагностика как ожидалась
Сторож полноты: все имена из замен есть в контрактах (WatchShims.swift 32, WatchKit.swift 10)
Сверка замен: 18 ожиданий «unavailable» совпали с SDK, контракты собираются с заменами
== 4. Типы часов: Watch/ + Shared/ + замены (модуль TrainerWatch) ==
Часы: 19 файлов (+1 замена), ошибок нет, предупреждений 0
typecheck-apps: ошибок нет, предупреждений в коде приложений: 0
```

Код выхода 0, 5,4-6,2 с с готовым кэшем. На прошлых кругах тот же итог был на коммитах `b9d2ed0` (6 и 3 файла), `e8e49ee` (20 и 17 файлов) и `159100c` (27 и 17 файлов).

**Мутационная проверка.** Каждая мутация в своей копии во временной папке. Файлы `Probe.swift` создавались только в копии. На прошлых кругах все мутации прогонялись на копиях `b9d2ed0` и `e8e49ee`; в последнем круге (после правок после повторной проверки) все они заново прогнаны на копии `16a053b` с итоговыми скриптами. Ниже реальные результаты последнего прогона:

| № | Мутация | Код | Этап | Первая ошибка |
|---|---|---|---|---|
| Т1 | `iOS/`: `s.fetchHeartbeatSeries()` у `HKHealthStore` | 1 | 1 | `value of type 'HKHealthStore' has no member 'fetchHeartbeatSeries'` |
| Т2 | `iOS/`: обработчик `HKHeartbeatSeriesQuery` с 4 параметрами | 1 | 1 | `contextual closure type ... expects 5 arguments, but 4 were used` |
| Т3 | `iOS/`: `HKSampleType.stateOfMindType()` (iOS 18) | 1 | 1 | `'stateOfMindType()' is only available in Mac Catalyst 18.0 or newer` |
| Т3к | то же внутри `if #available(iOS 18.0, *)` | 0 | | (проверка различает версии, а не запрещает символ) |
| Т4 | `Watch/`: `let probeCount: Int = "три"` | 1 | 4 | `cannot convert value of type 'String' to specified type 'Int'` |
| Т5 | `Watch/`: `let e: Int = session.associatedWorkoutBuilder().elapsedTime` | 1 | 4 | `cannot convert value of type 'TimeInterval' (aka 'Double') to specified type 'Int'` |
| Т5к | то же с `let e: TimeInterval` | 0 | | (код часов с API часов проходит через замены) |
| Т6 | `Watch/`: `func probe() -> Double { WKInterfaceDevice.current().batteryLevel }` | 1 | 4 | `cannot convert return expression of type 'Float' to return type 'Double'` |
| Т7 | замена: `elapsedTime` типа `Int` | 1 | 3 (проход Б) | `cannot convert value of type 'TimeInterval.Type' ... to expected argument type 'Int.Type'` |
| Т8 | замена: метка `configuration:` у `HKLiveWorkoutDataSource` | 1 | 3 (проход Б) | `incorrect argument label in call` |
| Т9 | замена: убран параметр `by stride:` | 1 | 3 (проход Б) | `'digitalCrownRotation(...)' is unavailable in iOS` (откат к объявлению SDK) |
| Т10 | контракт: метка `configuration:` у `HKLiveWorkoutDataSource` | 1 | 3 (проход А) | `incorrect message found` (компилятор подсказывает `incorrect argument label`) |
| Т11 | контракт: удалено одно ожидание | 1 | 3 (проход А) | `unexpected error produced: 'HKLiveWorkoutDataSource' is unavailable in Mac Catalyst` |
| Т12 | контракт: строка с ожиданием `{{cannot convert}}` | 1 | 3 (сторож) | `сторож ожиданий: ... разрешены только ожидания ошибки «is unavailable ...»` |
| Т13 | замена WatchKit: `batteryLevel: Double` | 1 | 3 (контракт WatchKit) | `cannot convert value of type 'Float.Type' to expected argument type 'Double.Type'` |
| Т14 | замена: убран `@unchecked Sendable` у `HKLiveWorkoutBuilder` | 1 | 2 (проход Б и этап 4 пропущены) | `class 'HKLiveWorkoutBuilder' must restate inherited '@unchecked Sendable' conformance` |
| Т15 | замена WatchKit: удалена последняя `}` | 1 | 2 (контракт WatchKit и этап 4 пропущены) | `expected declaration` |
| Т16 | `Watch/`: `#if os(watchOS)` | 1 | 0 (П2) | `ОШИБКА П2: Watch/Probe.swift:1: «#if os(watchOS)»` |
| Т17 | `Watch/`: `import UIKit` | 1 | 0 (П3) | `ОШИБКА П3: Watch/Probe.swift:1: «import UIKit»` (этап 4 при этом прошёл: UIKit в Catalyst есть) |
| Т18 | `Shared/`: `import SwiftUI` | 1 | 0 (П4) | `ОШИБКА П4: Shared/Probe.swift:1: «import SwiftUI»` |
| Т19 | `Watch/`: `WCSession.default.isPaired` | 1 | 0 (П5) | `ОШИБКА П5: Watch/Probe.swift:2` (этап 4 при этом прошёл) |
| Т20 | `Watch/`: `var probeCounter = 0` | 0 | | итог «предупреждений в коде приложений: 1» |
| Т20ф | то же с `--warnings-as-errors` | 1 | | `typecheck-apps: предупреждения считаются ошибками (1)` |
| Т21 | `TYPECHECK_SDK=/nonexistent` | 2 | | `не найден SDK macOS с Mac Catalyst (/nonexistent)` |
| Т22 | параметр `--foo` | 2 | | `неизвестный параметр --foo` и подсказка |
| Т23 | запуск из `/` на чистой копии | 0 | | |

Дополнительно (не из постановки):

| № | Мутация | Код | Этап | Первая ошибка |
|---|---|---|---|---|
| Д1 | модуль WatchKit собран без `-enable-library-evolution` | 1 | 3 (контракт WatchKit) | `expected warning not produced` |
| Д2 | замена: `workoutSession` обязательное, а не `HKWorkoutSession?` | 1 | 3 (проход Б) | `cannot convert value of type 'HKWorkoutSession?.Type' to expected argument type 'HKWorkoutSession.Type'` |
| Д3 | `iOS/`: `#if targetEnvironment(macCatalyst)` | 1 | 0 (П1) | `ОШИБКА П1: iOS/Probe.swift:1` |
| Д4 | `Shared/`: `@preconcurrency import Combine` | 1 | 0 (П4) | `ОШИБКА П4: Shared/Probe.swift:1` |
| Д5 | замена: убран случай `high` у `DigitalCrownRotationalSensitivity` | 1 | 2 | `type 'DigitalCrownRotationalSensitivity' has no member 'high'` |
| Д6 | замена: убран `@unchecked Sendable` у `HKLiveWorkoutDataSource` | 1 | 3 (проход Б) | `type 'HKLiveWorkoutDataSource' does not conform to the 'Sendable' protocol` |
| Д7 | контракт: ожидание со счётом `*` | 1 | 3 (сторож) | `сторож ожиданий` |
| Д8 | замена WatchKit: убран случай `full` | 1 | 3 (контракт WatchKit) | `type 'WKInterfaceDeviceBatteryState' has no member 'full'` |
| Д9 | `Watch/`: константа читается до присваивания | 1 | 4 | `constant 'x' used before being initialized` |
| Д10 | `iOS/`: несендабельный объект в `Task.detached` | 0 | | итог «предупреждений: 1» (`sending value of non-Sendable type ... risks causing data races`) |
| Д11 | `Shared/`: функция без `return` | 1 | 1 и 4 | `missing return in global function expected to return 'Int'` |
| Д12 | `Watch/`: второй `@main` | 1 | 4 | `'main' attribute can only apply to one type in a module` |

Добавлены после повторной проверки:

| № | Мутация | Код | Этап | Первая ошибка |
|---|---|---|---|---|
| Д13 | замена: из протокола `HKLiveWorkoutBuilderDelegate` убрано требование `workoutBuilderDidCollectEvent` | 1 | 3 (проход Б) | `value of type 'any HKLiveWorkoutBuilderDelegate' has no member 'workoutBuilderDidCollectEvent'` (до правки контракта код 0) |
| Д14 | `Watch/`: только `import SwiftUI`, `UIDevice.current.isBatteryMonitoringEnabled = true` и `UIDevice.current.batteryLevel` | 1 | 0 (П6) | `ОШИБКА П6: Watch/Probe.swift:4: «UIDevice.current...»` (этап 4 при этом прошёл) |
| Д15 | `Watch/`: только `import SwiftUI`, `_ = UIApplication.shared` | 1 | 0 (П6) | `ОШИБКА П6: Watch/Probe.swift:4: «_ = UIApplication.shared»` (этап 4 прошёл) |
| Д15б | `Watch/`: `struct ProbeBridge: UIViewRepresentable` (мост SwiftUI к UIKit) | 1 | 0 (П6) | `ОШИБКА П6: Watch/Probe.swift:3` (этап 4 тоже упал, но только потому, что в пробе реализованы не все методы протокола) |
| Д16 | `Watch/`: `UIColor.red`, `UIFont.systemFont(ofSize: 12)`, `UIImage(systemName: "heart")` | 0 | | контроль: разрешённые типы UIKit правило не трогает |
| Д17 | `Watch/`: `stateOfMindType()` внутри `if #available(watchOS 11.0, *)` | 1 | 0 (П7) и 4 | П7 и ложная ошибка этапа 4 `'stateOfMindType()' is only available in Mac Catalyst 18.0 or newer` |
| Д18 | `Watch/`: то же внутри `if #available(iOS 18.0, *)` | 1 | 0 (П7) | `ОШИБКА П7: Watch/Probe.swift:4: «if #available(iOS 18.0, *) {»` (этап 4 прошёл: без П7 это был бы ложный пропуск) |
| Д18к | `Watch/`: то же внутри `if #available(iOS 18.0, watchOS 11.0, *)` | 0 | | контроль: обе платформы названы |
| Д19 | `Watch/`: функция с `@available(watchOS 11.0, *)` | 1 | 0 (П7) и 4 | П7 и та же ложная ошибка этапа 4 |
| Д19к | `Watch/`: функция с `@available(iOS 18.0, watchOS 11.0, *)` | 0 | | контроль |
| Д20 | замена: в `HKLiveWorkoutBuilder` добавлено свойство `lapCount` без строки контракта | 1 | 3 (сторож полноты) | `в scripts/typecheck/WatchShims.swift есть объявления, которых не касается контракт ...: lapCount` (до сторожа код 0) |
| Д21 | замена: перегрузка `enableCollection(for:interval:)` без строки контракта | 1 | 3 (сторож полноты) | `...: interval` |
| Д22 | замена WatchKit: свойство `name` без строки контракта | 1 | 3 (сторож полноты) | `в scripts/typecheck/WatchKit.swift есть объявления, ...: name` |
| Д23 | замена: перегрузка `init(healthStore:)` у `HKLiveWorkoutDataSource` без строки контракта | 0 | | **не ловится**: метка `healthStore` в контракте уже есть, сторож сверяет имена, а не сигнатуры |

Все мутации, кроме Д23, дали ожидаемый код и этап; Д23 записана как известное ограничение сторожа полноты. Д9-Д12 с одним `-typecheck` не ловились бы (опыт в заметке, раздел 6). Ещё проверены крайние случаи подготовки: SDK с Catalyst 14.2, без ключа версии и с версией `abc` дают код 2; SDK с Catalyst 18.4 даёт строку «ВНИМАНИЕ»; нет папки `iOS/` или нет `.swift` в `Watch/` это ошибка своего этапа; пустой `Shared/` не ошибка.

## 6. Ограничения

Чего `check-apps.sh` **не** ловит:

- **Типы и API: проверено частично.** Этап 4 (`typecheck-apps.sh`, раздел 5.1) ловит опечатки в именах, неверные аргументы и типы, несуществующие модули, API новее iOS 17 без `if #available`, ошибки уровня SIL (переменная до присваивания, нет `return`, два `@main`). Для кода iPhone это почти проверка Xcode. Для часов слабее: не видны API, которых нет на watchOS, но есть в iOS (1054 пометки только в SwiftUI; частично закрыто правилами П1-П7, в том числе типы UIKit, которых нет на часах, но не их члены), различия версий watchOS 10 и iOS 17 (правило П7 требует называть в проверке версии обе платформы), ошибки в замене WatchKit (сверена только с документацией), новая перегрузка в замене, все метки которой уже есть в контракте, и код в ветке `#else` после `#if os(iOS)`. Это показывает только сборка в Xcode 16.4, сейчас она проходит.
- **Генерацию проекта.** Скрипт сам `xcodegen generate` не запускает. Отдельно проверено: XcodeGen 2.48.0 установлен, проект генерируется, обе цели собираются в Xcode 16.4, часы лежат внутри приложения iPhone в папке `Watch`. После правки `project.yml` нужно снова выполнить `xcodegen generate` и найти в `project.pbxproj` фазу `Embed Watch Content`, путь `$(CONTENTS_FOLDER_PATH)/Watch`, `INFOPLIST_FILE` и отсутствие `DEVELOPMENT_TEAM`.
- **Подпись и установку.** Подхватит ли Xcode команду из `Local.xcconfig` в окне подписи; распознает ли он возможности HealthKit и Workout processing по нашим файлам без нажатий в Signing & Capabilities; включит ли HealthKit для App ID при автоматической подписи Personal Team. Это наши выводы, проверка на первой сборке.
- **`CODE_SIGN_IDENTITY`.** Шаблон XcodeGen для iOS ставит старое имя `iPhone Developer`. При автоматической подписи это обычно принимается; если Xcode пожалуется, задать `Apple Development` в настройках цели.
- **Xcode 26 и новее** требуют встраивать часы в `PlugIns/`, а XcodeGen 2.48 пишет `Watch/` (issue #1613). Для Xcode 16.4 путь `Watch/` верный; при переходе на новый Xcode к этому вернуться.
- Где появится запрос прав HealthKit для часов: ожидаем на самих часах. Если часы попросят открыть iPhone, понадобятся `NSHealthUpdateUsageDescription` и обработка запроса на iPhone.
- Папка приложения в «Файлах» может появиться только после первого файла в `Documents` (по сообщениям разработчиков, не подтверждено).
- Иконок нет: приложения встанут с пустым значком (наш вывод). Имена символов SF Symbols проверятся в Xcode; неверное имя не ломает сборку, просто не рисует картинку.
- Что минимальная iOS 17 это пара к watchOS 10 по требованиям Apple к сопряжению, в `docs/research/` не записано (см. вопрос 7 ниже).

## 7. Порядок первой сборки

Когда появится Xcode 16.4 (по `signing-free-account.md`, разделы 2-3):

1. Пользователь ставит Xcode 16.4, при первом запуске выбирает платформы iOS и watchOS. С его согласия: `brew install xcodegen`.
2. В корне репозитория `xcodegen generate`, открыть `Trainer.xcodeproj`.
3. Xcode > Settings > Accounts: добавить Apple ID, появится Personal Team.
4. Цель TrainerPhone > Signing & Capabilities: выбрать Personal Team. Затем узнать Team ID командой `grep -m1 DEVELOPMENT_TEAM Trainer.xcodeproj/project.pbxproj`, скопировать `Config/Local.xcconfig.example` в `Config/Local.xcconfig`, вписать туда значение и повторить `xcodegen generate`. Команда подхватится обеими целями и переживёт перегенерацию (наш вывод, проверить).
5. Убедиться, что в Signing & Capabilities у обеих целей виден HealthKit, у часов Background Modes > Workout processing, а в Build Phases у TrainerPhone есть Embed Watch Content.
6. Удалить с iPhone и часов другие приложения, подписанные этим Apple ID (лимит 3 на устройство).
7. Подключить iPhone кабелем, нажать «Доверять этому компьютеру», включить Developer Mode на iPhone и на часах (Настройки > Конфиденциальность и безопасность > Режим разработчика). На Mac включить Wi-Fi и Bluetooth, Mac и часы в одной сети с диапазоном 2,4 ГГц (часы SE 1 умеют только его).
8. Выбрать схему TrainerPhone и iPhone, запустить. Если iPhone пишет «Ненадёжный разработчик»: Настройки > Основные > VPN и управление устройством, доверить свой Apple ID.
9. Выбрать схему TrainerWatch и часы, запустить. iPhone остаётся на кабеле, часы разблокированы. Первое копирование символов с часов может идти долго (по сообщениям пользователей около часа), часам нельзя гаснуть.
10. Проверить: на iPhone анкета, после неё вкладки «Сегодня», «Прогресс», «Программа», «Профиль» (`docs/defense/phone-app.md`); на часах «Начать тренировку»; под значками «Тренер».

## 8. Вопросы комиссии

1. **Зачем XcodeGen, если есть Xcode?** Проект Xcode хранится в нечитаемом `project.pbxproj`, который плохо сливается в git. `project.yml` короткий, читается целиком и проверяется скриптом без Xcode. Проект создаётся из него одной командой.
2. **Почему приложение часов одной целью?** Это современная схема с Xcode 14, такие приложения ставятся на watchOS 7 и новее, а у нас watchOS 10. Она тратит 2 App ID вместо 3 при лимите бесплатного аккаунта 10 за 7 дней и проще устроена.
3. **Зачем каждое разрешение и почему на iPhone нет права записи в «Здоровье»?** iPhone читает пульс покоя, вариабельность, межударные интервалы и сон для индекса готовности. Часы читают пульс для таймера отдыха и сохраняют тренировку (запись). Датчики движения нужны для счёта повторений. iPhone в «Здоровье» ничего не пишет, а лишний ключ был бы лишним обещанием пользователю.
4. **Почему `WKBackgroundModes` в Info.plist, а не в правах?** Это свойство приложения, а не право в профиле подписи (ответ инженера Apple). В файле прав он ломает подпись; скрипт это ловит (мутация М4).
5. **Что будет через 7 дней?** Бесплатный профиль истечёт, приложения перестанут запускаться. Раз в 6 дней их переустанавливаем из Xcode поверх старых, не удаляя, чтобы не потерять данные; записи заранее передаём на iPhone и копируем через «Файлы».
6. **Почему не Swift 6?** Код пишется без компилятора, и в Swift 6 любое замечание о гонках данных стало бы ошибкой сборки. `SWIFT_STRICT_CONCURRENCY = complete` показывает те же замечания предупреждениями. Общая логика уже проверена в Swift 6 самотестом. На Swift 6 переходим после первой сборки и разбора предупреждений.
7. **Почему минимальные iOS 17 и watchOS 10?** Часы SE 1-го поколения обновляются максимум до watchOS 10.6.2, выше нельзя. iOS 17 вышла вместе с watchOS 10 и даёт те же новые API (например, `ContentUnavailableView`). iPhone пользователя на iOS 18.4.1 подходит. Эти минимальные версии можно отлаживать и в Xcode 16.4, и в новейшем Xcode 27 (iOS 17+, watchOS 10+ по таблице Apple в `apple-platform.md`, раздел 6). Что watchOS 10 требует iPhone с iOS 17, это сведения Apple о сопряжении, в наших заметках пока не записаны.
8. **Как проверяли, пока не было Xcode, и что осталось непроверенным?** Синтаксис Swift через `swiftc -parse`, plist через `plutil -lint`, 14 проверок согласованности настроек, типы через Mac Catalyst. Все мутации (21 для настроек, Т1-Т23 и 26 дополнительных Д1-Д23 с Д15б, Д18к, Д19к для проверки типов) дали ожидаемый результат: ошибки скрипты поймали, контрольные (Т3к, Т5к, Т20, Т23, Д10, Д16, Д18к, Д19к) прошли. Одна дополнительная мутация (Д23, перегрузка в замене с уже знакомыми метками) не ловится и записана как ограничение. Теперь Xcode 16.4 и XcodeGen 2.48.0 установлены: проект генерируется, обе цели собираются, приложение на iPhone установлено с подписью Personal Team. На часы приложение ещё не ставили.
9. **Как вы проверяли код для iPhone и часов, пока Xcode не было?** В Command Line Tools есть SDK macOS 15.5, а в нём библиотеки Mac Catalyst 18.5, это API iOS для Mac. Компилятор `swiftc` с целью `arm64-apple-ios17.0-macabi` проверяет по ним типы кода iPhone и часов и строит SIL (без машинного кода и подписи). API часов, которых в Catalyst нет, подставляются заменами. Сейчас Xcode 16.4 установлен, обе цели собираются, а эта проверка осталась как быстрая.
10. **Почему проверке кода iPhone через Mac Catalyst можно доверять?** Версии Catalyst совпадают с версиями iOS (macOS 15.5 = Catalyst 18.5 = SDK iOS в Xcode 16.4), а компилятор наследует доступность Catalyst от iOS. Поиск по заголовкам HealthKit, CoreMotion, WatchConnectivity и UIKit не нашёл расхождений версий для нужных API. Опыты: ошибка в имени метода, в числе параметров обработчика и вызов API iOS 18 без `if #available` ловятся, а внутри `if #available` проходит.
11. **Чем проверка кода часов слабее и как вы это компенсировали?** Код часов проверяется как код iOS, поэтому API, которые есть в iOS и нет на watchOS, проверка пропустит (в SwiftUI 1054 пометки), версии проверяются по iOS 17, а не по watchOS 10. Компенсация: правила текста П1-П7 для случаев, которые проверены опытами: типы UIKit, которых на часах нет (`UIDevice`, `UIApplication`; в Catalyst они видны даже через один `import SwiftUI`), `os(watchOS)`, члены `WCSession` только для iPhone, проверка версии только для одной платформы. Чего правила не закрывают (1054 пометки SwiftUI, члены разрешённых типов UIKit вроде `UIColor.systemBackground`), записано в документах: окончательный ответ даст сборка в Xcode.
12. **Что такое замены (shim) и почему они не прячут ошибки?** Это свои объявления API часов с теми же сигнатурами, что в SDK, только для проверки (тела `fatalError`, в приложение не входят). Чтобы ошибка в замене не спрятала ошибку в коде, есть контракт: один файл компилируется против настоящего SDK в режиме `-verify` (разрешены только ошибки «недоступно», заранее записанные) и против замен. Если в замене сломать тип или метку, контракт не сходится, и скрипт падает (мутации Т7-Т9, Д2). Типы закрепляются точно через параметр `inout`. Замену WatchKit сверить не с чем, её подтверждают только ссылки на документацию.
13. **Ловит ли проверка API новее iOS 17 без `if #available`?** Да: `HKSampleType.stateOfMindType()` из iOS 18 даёт `is only available in Mac Catalyst 18.0 or newer` (мутация Т3), а внутри `if #available(iOS 18.0, *)` проходит (Т3к). Для часов версия проверяется по iOS 17, а не по watchOS 10 (как с этим жить, вопрос 15).
14. **Что осталось непроверенным на устройствах?** Установка и работа приложения на часах. Генерация проекта и сборка обеих целей в Xcode 16.4 проходят, приложение на iPhone установлено. Не сверены замена WatchKit с SDK watchOS 11.5 построчно и номер сборки SDK из Command Line Tools (24F74) с SDK внутри Xcode.
15. **Как писать проверку версии в коде часов?** Называть обе платформы: `if #available(iOS 18.0, watchOS 11.0, *)`. Проверка через Catalyst смотрит только на условие для iOS, а часы только на условие для watchOS. С одним `watchOS 11.0` проверка даёт ложную ошибку (мутация Д17), с одним `iOS 18.0` ложно проходит, хотя на часах условие всегда истинно (Д18). Правило П7 ловит оба случая.
16. **Чем страшна замена, которой не пользуется контракт, и как это проверено?** Её никто не сверяет с SDK: лишнее свойство в замене прошло бы проверку, а в Xcode код с ним не собрался бы. Сторож полноты требует, чтобы каждое имя из замен (тип, член, случай, метка параметра) было в контракте (мутации Д20-Д22). Перегрузку с уже знакомыми метками он не видит (Д23).

## 9. Источники

Заметки проекта:

- `docs/research/signing-free-account.md`: возможности и лимиты бесплатного Apple ID, Developer Mode, подключение часов, еженедельная переустановка.
- `docs/research/apple-platform.md`: watchOS 10.6.2 как предел для SE 1, Xcode 16.4 на macOS 15.5, SDK и поддерживаемые версии, `CMSensorRecorder`.
- `docs/research/typecheck-without-xcode.md`: проверка типов через Mac Catalyst, все опыты, где Catalyst расходится с iOS и watchOS, замены и контракт, что не подтверждено.

XcodeGen 2.48.0:

- ProjectSpec: https://github.com/yonaskolb/XcodeGen/blob/2.48.0/Docs/ProjectSpec.md
- Встраивание часов (Embed Watch Content) и обработка Info.plist (`generateTarget`, `getInfoPlists`): https://github.com/yonaskolb/XcodeGen/blob/2.48.0/Sources/XcodeGenKit/PBXProjGenerator.swift
- Настройки Debug (`SWIFT_ACTIVE_COMPILATION_CONDITIONS: DEBUG`): https://github.com/yonaskolb/XcodeGen/blob/2.48.0/SettingPresets/Configs/debug.yml
- `shouldEmbed`, `isApp`, `isExecutable`: https://github.com/yonaskolb/XcodeGen/blob/2.48.0/Sources/ProjectSpec/XCProjExtensions.swift
- Фазы по расширению файла: https://github.com/yonaskolb/XcodeGen/blob/2.48.0/Sources/ProjectSpec/FileType.swift
- Шаблоны настроек: https://github.com/yonaskolb/XcodeGen/tree/2.48.0/SettingPresets
- Issue #1463 (`supportedDestinations` без Embed Watch Content): https://github.com/yonaskolb/XcodeGen/issues/1463
- Issue #1613 (Xcode 26, `PlugIns/`): https://github.com/yonaskolb/XcodeGen/issues/1613

Apple:

- Xcode 14 Release Notes (одна цель для часов): https://developer.apple.com/documentation/xcode-release-notes/xcode-14-release-notes
- WKApplication: https://developer.apple.com/documentation/bundleresources/information-property-list/wkapplication
- WKCompanionAppBundleIdentifier: https://developer.apple.com/documentation/bundleresources/information-property-list/wkcompanionappbundleidentifier
- WKRunsIndependentlyOfCompanionApp: https://developer.apple.com/documentation/bundleresources/information-property-list/wkrunsindependentlyofcompanionapp
- WKBackgroundModes: https://developer.apple.com/documentation/bundleresources/information-property-list/wkbackgroundmodes
- NSMotionUsageDescription: https://developer.apple.com/documentation/bundleresources/information-property-list/nsmotionusagedescription
- NSHealthShareUsageDescription, NSHealthUpdateUsageDescription: https://developer.apple.com/documentation/bundleresources/information-property-list/nshealthshareusagedescription , https://developer.apple.com/documentation/bundleresources/information-property-list/nshealthupdateusagedescription
- Права HealthKit: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.healthkit , https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.healthkit.access
- UILaunchScreen и экран запуска: https://developer.apple.com/documentation/bundleresources/information-property-list/uilaunchscreen , https://developer.apple.com/documentation/xcode/specifying-your-apps-launch-screen
- UIFileSharingEnabled, LSSupportsOpeningDocumentsInPlace: https://developer.apple.com/documentation/bundleresources/information-property-list/uifilesharingenabled , https://developer.apple.com/documentation/bundleresources/information-property-list/lssupportsopeningdocumentsinplace
- Формат xcconfig (`#include?`, относительные пути): https://help.apple.com/xcode/mac/current/en.lproj/dev745c5c974.html
- Порядок приоритета настроек: https://developer.apple.com/documentation/xcode/configuring-the-build-settings-of-a-target
- Справочник настроек (`SWIFT_STRICT_CONCURRENCY`, `INFOPLIST_EXPAND_BUILD_SETTINGS`): https://developer.apple.com/documentation/xcode/build-settings-reference
- Префикс bundle ID встроенного приложения: https://help.apple.com/xcode/mac/current/en.lproj/deve70ea917b.html
- SwiftUI: ContentUnavailableView, Tab, tabItem: https://developer.apple.com/documentation/swiftui/contentunavailableview , https://developer.apple.com/documentation/swiftui/tab , https://developer.apple.com/documentation/swiftui/view/tabitem(_:)
- Xcode 16.4 Release Notes (SDK iOS 18.5, watchOS 11.5, macOS 15.5): https://developer.apple.com/documentation/xcode-release-notes/xcode-16_4-release-notes
- CMMotionManager (ключ `NSMotionUsageDescription` не упомянут): https://developer.apple.com/documentation/coremotion/cmmotionmanager
- Документация символов в заменах (WKInterfaceDevice, HKWorkoutSession, HKLiveWorkoutBuilder, HKLiveWorkoutDataSource, digitalCrownRotation): ссылки в `docs/research/typecheck-without-xcode.md` и у каждого объявления в `scripts/typecheck/`
- UIKit на watchOS (правило П6), списки платформ в документации: есть на часах UIColor https://developer.apple.com/documentation/uikit/uicolor , UIImage https://developer.apple.com/documentation/uikit/uiimage , UIFont https://developer.apple.com/documentation/uikit/uifont ; нет на часах UIDevice https://developer.apple.com/documentation/uikit/uidevice , UIApplication https://developer.apple.com/documentation/uikit/uiapplication , UIColor.systemBackground https://developer.apple.com/documentation/uikit/uicolor/systembackground (остальные в заметке, источники [22]-[29])

Компилятор Swift:

- Наследование доступности Catalyst от iOS (`inheritsAvailabilityFromPlatform`): https://github.com/swiftlang/swift/blob/release/6.1/lib/AST/PlatformKind.cpp
- Свой тип заслоняет импортированный: https://github.com/swiftlang/swift/blob/release/6.1/lib/AST/NameLookup.cpp
- Штраф за недоступное объявление (`SK_Unavailable`): https://github.com/swiftlang/swift/blob/release/6.1/include/swift/Sema/ConstraintSystem.h
- Режим `-verify`: https://github.com/swiftlang/swift/blob/main/docs/Diagnostics.md
- `-strict-concurrency=complete`: https://www.swift.org/migration/documentation/swift-6-concurrency-migration-guide/enabledataracesafety

Форум разработчиков Apple:

- `WKBackgroundModes` это ключ Info.plist, а не право (ответ инженера Apple): https://developer.apple.com/forums/thread/786958
- Пустой `healthkit.access` и ошибки подписи: https://developer.apple.com/forums/thread/671352
- ValidateEmbeddedBinary и версии часов: https://developer.apple.com/forums/thread/702394 ; TN2420: https://developer.apple.com/library/archive/technotes/tn2420/_index.html
