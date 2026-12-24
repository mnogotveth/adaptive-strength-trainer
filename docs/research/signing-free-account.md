# Подпись приложения бесплатным аккаунтом Apple (Personal Team)

## Коротко

Бесплатного Apple ID (в Xcode он называется Personal Team) по официальной таблице Apple хватает для всех возможностей проекта. HealthKit и фоновые режимы, включая Workout processing, разрешены бесплатному аккаунту и на iOS, и на watchOS. CoreMotion, WatchConnectivity и доступ из приложения «Файлы» вообще не требуют особых прав, это только строки в Info.plist. Главная плата за бесплатность: профиль подписи живёт 7 дней, потом приложения на iPhone и часах перестают запускаться, и их нужно раз в неделю заново поставить из Xcode. Остальные лимиты (10 App ID за 7 дней, 3 устройства, 3 приложения на устройство) проекту не мешают: нужны 2 App ID и 2 устройства. Что сделать студенту: войти в Xcode 16.4 своим Apple ID, выбрать Personal Team и уникальный bundle ID, включить Developer Mode на iPhone и на часах, подключить iPhone кабелем, держать Mac, iPhone и часы в одной сети Wi-Fi с диапазоном 2,4 ГГц и включить Bluetooth на Mac, доверить разработчика на iPhone, раз в неделю переустанавливать оба приложения поверх старых и регулярно выгружать собранные данные. Платная программа (99 USD в год) даёт профили примерно на год и TestFlight, но загрузка сборок в TestFlight сейчас требует Xcode 26, а он не ставится на macOS 15.5. Что связка «Personal Team, часы, HealthKit» собирается и ставится, следует из таблицы Apple и косвенно из ответа инженера Apple на форуме, но прямого отчёта именно о такой конфигурации нет: это надо проверить на первой сборке.

Дата проверки фактов: 2026-11-22.

Номера в квадратных скобках ведут к списку источников в конце.

## 1. Какие возможности доступны бесплатному аккаунту

У Apple есть таблицы «Supported capabilities» отдельно для iOS [1] и для watchOS [2]. В них три столбца: ADP (платная программа), ADEP (корпоративная программа) и Apple Developer. Последний столбец Apple описывает как владельцев Apple Account, которые приняли соглашение разработчика бесплатно и не могут распространять приложения. Это и есть бесплатный аккаунт.

Что нужно проекту и что говорит таблица:

| Что нужно | Как это устроено в Xcode | Бесплатно на iOS | Бесплатно на watchOS | Источник |
|---|---|---|---|---|
| HealthKit: `HKWorkoutSession`, `HKLiveWorkoutBuilder`, чтение HRV SDNN, `HKHeartbeatSeriesSample`, пульс покоя, сон | Capability HealthKit, право (entitlement) `com.apple.developer.healthkit` | да | да | [1], [2], [6] |
| Фоновый режим Workout processing на часах | Capability Background Modes; Xcode пишет `workout-processing` в ключ `WKBackgroundModes` в Info.plist | да | да | [1], [2], [4], [5] |
| CoreMotion `deviceMotion` | Не capability. По документации ключ `NSMotionUsageDescription` обязателен для API, которые читают данные о движении, «в том числе» `CMSensorRecorder`, `CMPedometer`, `CMMotionActivityManager` и `CMMovementDisorderManager`; `CMMotionManager` (наш `deviceMotion`) в этом перечне нет, и в документации класса ключ не упомянут. Перечень открытый, поэтому ключ на часах всё равно стоит | не требуется | не требуется | [7], [44] |
| WatchConnectivity, передача файлов | Не capability, обычный фреймворк | не требуется | не требуется | [8] |
| Файлы в приложении «Файлы» | Ключи Info.plist `UIFileSharingEnabled` и `LSSupportsOpeningDocumentsInPlace`, не capability | не требуется | не требуется | [9], [10] |

Подробности.

HealthKit. В обеих таблицах строка HealthKit отмечена во всех трёх столбцах, то есть и для бесплатного аккаунта [1], [2]. Отдельная строка HealthKit Estimate Recalibration бесплатному аккаунту недоступна, но проекту она не нужна. По статье Apple, при добавлении capability Xcode подключает фреймворк, добавляет право HealthKit в файл entitlements и при автоматической подписи сам включает HealthKit для App ID [6]. Вложенную галочку Clinical Health Records включать не нужно: проекту она не нужна, а на watchOS клинические записи вообще недоступны [6].

Workout processing. Статья Apple о тренировках говорит, что сеансу тренировки нужен фоновый режим Workout processing [4]. Ключ `WKBackgroundModes` появляется в Info.plist, когда в Xcode включают Background Modes [5]. Строка Background modes в таблицах доступна бесплатному аккаунту [1], [2]. Кроме того, это вообще не право в профиле, а свойство Info.plist: так ответил инженер Apple (DTS) на форуме в июне 2025 [11]. Отсюда практическая ловушка: если Xcode пишет, что в профиле нет права UIBackgroundModes, значит, ключ по ошибке попал в файл entitlements вместо Info.plist.

Косвенное подтверждение на практике. В июне 2026 на форуме разбирали приложение для iOS с приложением для часов, HealthKit и App Groups; коллеги автора собирали его каждый на своём бесплатном Personal Team. Инженер Apple подтвердил, что App ID с HealthKit принадлежит одной команде, и назвал разумным обходом отдельный bundle ID для каждого разработчика на его бесплатной команде [12]. Значит, бесплатная команда может подписать приложение с HealthKit для iPhone и часов. Прямого отчёта «Personal Team, `HKWorkoutSession` на часах, всё работает» не найдено.

Что бесплатному аккаунту недоступно (по тем же таблицам [1], [2]): iCloud (CloudKit, iCloud documents, key-value storage), Push notifications, Sign in with Apple, Associated domains, App Attest, Siri, Time Sensitive Notifications и другие. Проекту они не нужны. Одно следствие: выгрузку данных через контейнер iCloud Drive планировать нельзя, а выгрузка через «Файлы» по `UIFileSharingEnabled` работает без iCloud. App groups бесплатному аккаунту доступны, если понадобятся.

## 2. Ограничения бесплатного аккаунта

Официальный текст Apple на странице об аккаунте разработчика (раньше она называлась Choosing a Membership) [3]:

- если аккаунт не состоит в программе, Xcode показывает его как Personal Team, а App ID, устройства, сертификаты и профили управляются только из Xcode; приложения нужно периодически заново ставить на устройство;
- можно зарегистрировать до 10 App ID, каждый истекает через 7 дней;
- можно зарегистрировать до 3 устройств, регистрация истекает через 7 дней;
- можно установить до 3 приложений на одно устройство;
- профиль, который разрешает установку на устройство, истекает через 7 дней после выдачи; после этого приложение нужно пересобрать и переустановить.

В той же таблице: у бесплатного аккаунта есть проверка на своём устройстве через Xcode, но нет портала Certificates, Identifiers & Profiles, App Store Connect и TestFlight [3]. Инженер Apple на форуме подтвердил, что портал доступен только платным разработчикам, а сертификаты Personal Team Xcode продлевает сам (сентябрь 2023) [14]. В августе 2024 он же назвал ограничения Personal Team существенными и сослался на ту же страницу [15].

Что это значит для проекта:

- App ID: приложение для iPhone и приложение для часов, всего 2, если часы собраны одной целью (target), как в современных шаблонах Xcode. Старая схема «приложение и расширение WatchKit» заняла бы 3. Каждая смена bundle ID тратит ещё один App ID из 10 на 7 дней, поэтому bundle ID лучше выбрать сразу и не менять.
- Устройства: iPhone и часы, 2 из 3.
- Приложения: 3 на устройство. В 2020 году разработчик с бесплатным аккаунтом (Xcode 11.6) поставил две пары «приложение для iPhone плюс приложение для часов», и на второй паре часы выдали ошибку о максимуме приложений для бесплатных профилей; после удаления первого приложения с часов всё встало [13]. Вывод: перед установкой удалить с iPhone и часов другие приложения, подписанные этим же бесплатным аккаунтом.

Ставится ли приложение для часов с бесплатным аккаунтом. Да. Документация Xcode прямо допускает подпись личным Apple Account: Xcode сам регистрирует устройство и создаёт профиль [21]. Для приложения часов, которое зависит от приложения для iPhone, Xcode Help велит выбрать схему часов, часы как устройство запуска и подключить iPhone, сопряжённый с часами [22]. Отчёты с бесплатным аккаунтом и часами есть на форуме [13], [12]. Отдельной фразы Apple «часы с бесплатным аккаунтом работают» нет.

Доверие разработчику. При первой установке с Personal Team iPhone может показать «Ненадёжный разработчик». По сообщениям на форуме, нужно зайти в Настройки > Основные > VPN и управление устройством, в разделе «Приложение разработчика» выбрать свой Apple ID и нажать «Доверять» [18]. Для часов в старом ответе на форуме (2016) советовали при первом запуске открыть приложение на часах вручную и подтвердить доверие [19]. Это опыт пользователей, не документация Apple.

Еженедельная переустановка (порядок составлен по требованию Apple «пересобрать и переустановить» [3] и шагам запуска [21], [22]):

1. Раз в 6 дней, не дожидаясь 7-го, подключить iPhone кабелем к Mac, разблокировать iPhone и часы.
2. В Xcode 16.4 выбрать схему приложения для iPhone и запустить на iPhone. Затем выбрать схему часов и запустить на часах.
3. Ставить поверх старой версии. Не удалять приложение перед переустановкой: удаление стирает его данные.
4. Открыть оба приложения и убедиться, что они запускаются.

Если неделя пропущена, приложения не запускаются до переустановки. Сохранятся ли при этом данные внутри приложения, Apple не пишет (см. «Не подтверждено»). Поэтому записи тренировок лучше передавать с часов на iPhone сразу после тренировки, а с iPhone регулярно копировать через «Файлы».

Интернет при первом запуске. Apple пишет, что приложения, подписанные платными командами, созданными после 6 июня 2021, при первом запуске проверяют сертификат через сервис ppq.apple.com и без интернета могут не запуститься [20]. Про бесплатные команды страница молчит. На всякий случай iPhone при первом запуске должен быть в сети.

Если позже перейти на платную программу. Bundle ID, однажды зарегистрированный на Personal Team, нельзя перенести в другую команду, а портала, чтобы его удалить, у бесплатного аккаунта нет. Инженер Apple в августе 2026 посоветовал просто сменить bundle ID [16]; похожий случай с часами описан в 2020 [17]. Новый bundle ID для системы означает новое приложение: его данные начнутся с нуля, а доступ к HealthKit придётся разрешить заново. Сами записи в «Здоровье» останутся. Поэтому перед сменой аккаунта нужно выгрузить данные приложения.

## 3. Developer Mode и подключение часов к Xcode

Начиная с iOS 16 и watchOS 9 без Developer Mode нельзя ставить, запускать и отлаживать приложения из Xcode (WWDC22, сессия «Meet Developer Mode») [24].

Как включить (статья Apple [23]):

- iPhone: Настройки > Конфиденциальность и безопасность > Режим разработчика (в разделе «Безопасность»). Появится предупреждение, нужно нажать «Перезапустить». После перезапуска подтвердить включение и ввести код-пароль.
- Часы: тот же путь в настройках часов. После перезапуска нажать «Включить», затем «Доверять», если появится, и ввести код-пароль часов.
- Переключатель появляется в настройках только после того, как устройство начали сопрягать с Mac или уже сопрягали. Значит, сначала подключить устройство к Xcode, потом искать переключатель [23].
- Чтобы подключить часы, Developer Mode нужен и на iPhone, и на часах [25].

Поддержка версий. По таблице Apple, Xcode 16.4 ставится на macOS Sequoia 15.3 и новее, на устройстве поддерживает iOS 15 и новее и watchOS 7 и новее, в симуляторе watchOS 8 и новее [27]. Значит, macOS 15.5, iPhone на iOS 18.4.1 и часы на watchOS 10 подходят.

Где это в Xcode 16.4. Текущая документация Apple описывает окно Device Hub из более новых Xcode [21], [25]. В Xcode 16.4 то же делается в окне Window > Devices and Simulators, вкладка Devices [26].

Порядок подключения (по документации Apple [22], [23], [25] и ответам инженеров Apple на форуме [29], [35]):

1. На Mac включить Wi-Fi и Bluetooth. Mac, iPhone и часы должны быть в одной сети, и сеть не должна блокировать Bonjour [29].
2. Apple Watch SE 1-го поколения умеет Wi-Fi только 802.11b/g/n на 2,4 ГГц [28]. Значит, в сети должен быть диапазон 2,4 ГГц. Новая документация Apple отдельно требует для Series 5 и старше, чтобы Mac был в той же Bonjour-совместимой сети Wi-Fi, что и часы, иначе часы не появятся [25].
3. Подключить iPhone кабелем, на iPhone нажать «Доверять этому компьютеру», включить Developer Mode, дождаться, пока iPhone появится в Devices and Simulators.
4. Разблокировать часы и держать рядом с iPhone. Включить Developer Mode на часах. Нажать «Доверять» на iPhone и на часах [25]. Часы появятся в списке под iPhone.
5. При первом подключении Xcode копирует с часов символы системы. Инженер Apple пишет, что часы должны оставаться разблокированными, пока Xcode готовит их к отладке, иначе подготовку придётся начинать заново [35]. По сообщениям пользователей, первое копирование может идти около часа [33].
6. Пока запускаете приложение на часах, держать iPhone подключённым кабелем. Новая документация Apple говорит, что для более ранних iOS (чем поддерживает новейший Xcode) iPhone должен оставаться подключённым кабелем, чтобы запускать приложение на любых часах [25]. Что это верно и для Xcode 16.4 с iOS 18, наш вывод.

Известные проблемы (все из форума, кроме отмеченных ответов инженеров Apple):

- Нет переключателя Developer Mode на часах. Длинная тема 2022-2024 годов, watchOS 9 и 10 [30]. Инженер Apple ответил, что переключатель внизу раздела «Конфиденциальность и безопасность». Пользователи помогали себе так: включить Bluetooth на Mac; попытаться запустить приложение часов из Xcode, чтобы часы сами попросили включить режим; разорвать и заново установить связь iPhone с Xcode; очистить список доверенных компьютеров и перезапустить часы. Общего решения нет.
- Май 2025, конфигурация, очень близкая к нашей: Series 9, watchOS 10.4, Xcode 16.3, macOS 15.5. Переключатель не появился, ответов нет [31].
- Сентябрь 2024, Xcode 16.0: часы не появлялись в Xcode, пока на Mac не включили Bluetooth. В апреле 2025 другой пользователь добавил проблемы, когда Mac подключён по Ethernet, а часы в Wi-Fi другой подсети [32].
- Зависание на «Copying shared cache symbols», Xcode 16.3, студент с приложением на `HKWorkoutSession` [33]. Советы пользователей: не давать часам гаснуть (у SE 1-го поколения нет Always On, поэтому поставить возврат к циферблату через 1 час), не давать Mac засыпать, держать Xcode на переднем плане, все устройства в одной сети.
- Таймаут туннеля, часы в состоянии «Waiting to Reconnect», Xcode 16.4 и watchOS 11.2, апрель 2026, решения нет [34].
- В Xcode 26 и 27 таких жалоб ещё больше [35]. Это не наша версия, но видно, что связь Xcode с часами хрупкая. Пользователи советуют сеть 2,4 ГГц или точку доступа с iPhone и перезапуск всех трёх устройств. Инженер Apple добавил, что повторный запрос доверия появляется только после того, как iPhone заново подключить кабелем [35].

Вывод: на подключение часов в первый раз стоит заложить отдельный вечер.

## 4. Что меняет платная программа

Цена: 99 USD за год членства или эквивалент в местной валюте, где он есть [38].

Профили. Бесплатные профили живут 7 дней [3]. Для платной программы инженер Apple в апреле 2026 написал, что профили Ad Hoc живут около года, а профили разработки имеют похожий предел [36]. Точного числа для профилей разработки Apple не публикует. На практике еженедельная переустановка исчезает.

Устройства: до 100 устройств каждого типа (iPhone, Apple Watch и т.д.) на год членства [37].

Портал Certificates, Identifiers & Profiles и App Store Connect: появляется доступ [3]. Можно смотреть и удалять App ID, создавать профили вручную.

Возможности: все отмеченные в столбце ADP, в том числе iCloud и Push notifications [1], [2]. Проекту они сейчас не нужны.

TestFlight:

- сборку можно тестировать до 90 дней [42];
- внутренние тестировщики: до 100 участников своей команды; внешние: до 10 000, при этом сборка может пройти проверку App Review [42];
- приложение для часов ставится через TestFlight на сопряжённом iPhone; для приложений часов нужен watchOS 9 или новее, для iPhone iOS 16 или новее [43]. Наши устройства подходят.

Главная преграда для TestFlight. С 28 апреля 2026 всё, что загружается в App Store Connect, должно быть собрано в Xcode 26 или новее с SDK версии 26 [41]. Сборки для TestFlight загружаются туда же (страница прямо не упоминает TestFlight, но других путей загрузки нет). Xcode 26.0.1-26.3 требуют macOS Sequoia 15.6 или новее, а Xcode 26.4.1 и новее требуют macOS Tahoe 26.2 или новее [27]. На macOS 15.5 Xcode 26 не ставится, значит, даже с платной программой TestFlight недоступен, пока Mac не обновлён хотя бы до 15.6. Если обновить, Xcode 26.0.1-26.3 всё ещё собирает для iOS 15+ и watchOS 8+ и ставит на устройства с iOS 15+ и watchOS 8+ [27], то есть часы на watchOS 10 остаются в деле.

Льготы. Освобождение от платы дают только некоммерческим организациям, аккредитованным учебным заведениям и государственным органам; частным лицам нет [39]. Программа iOS Developer University Program закрыта 15 мая 2024; вместо неё аккредитованные учебные заведения могут вступить в Apple Developer Program бесплатно [40]. Если у университета есть такая команда, студента можно было бы добавить в неё участником. Есть ли она у университета студента, неизвестно.

Вывод для диплома: для одного студента со своими устройствами платная программа в основном избавляет от еженедельной переустановки. TestFlight без обновления macOS всё равно недоступен.

## Не подтверждено

- Прямого отчёта «Personal Team, приложение для часов с `HKWorkoutSession` и `HKLiveWorkoutBuilder`, установка и запуск работают» не найдено. Вывод опирается на таблицы Apple [1], [2] и косвенный ответ инженера Apple [12]. Проверить на первой сборке.
- Как именно считается лимит «3 приложения на устройство» для пары «iPhone плюс часы». Есть только наблюдение пользователя 2020 года на Xcode 11.6 [13].
- Сохраняются ли данные приложения (папка Documents на iPhone, записи на часах), если профиль истёк, а потом приложение переустановили из Xcode поверх. Документации Apple об этом не найдено. Обычно данные сохраняются, если bundle ID и команда те же и приложение не удаляли, но это не проверено.
- Нужна ли бесплатной команде проверка через ppq.apple.com при первом запуске. Apple описывает её только для платных команд, созданных после 6 июня 2021 [20].
- Точный срок профиля разработки в платной программе. Есть только слова инженера Apple «около года» про Ad Hoc и «похожий предел» про разработку [36].
- Относится ли Apple Watch SE 1-го поколения (процессор S5) к «Series 5 и старше» в документации Apple [25]. На вывод «держать Mac и часы в одной сети» это не влияет.
- Требование держать iPhone подключённым кабелем при запуске на часах взято из документации для более новых Xcode [25]. Для Xcode 16.4 это наш вывод, а не прямое утверждение Apple.
- Шаги доверия разработчику для Personal Team (раздел «Приложение разработчика» на iPhone, подтверждение на часах) взяты только из форума [18], [19].
- Советы по подключению часов (сеть 2,4 ГГц, точка доступа с iPhone, возврат к циферблату через 1 час, перезапуски) это опыт пользователей форума, не рекомендации Apple [30], [32], [33], [35].
- Можно ли оплатить Apple Developer Program из страны и картой студента, не проверялось.

## Источники

Номера совпадают со ссылками в тексте. Пометка «форум» означает форум разработчиков Apple; DTS: инженер технической поддержки Apple.

- [1] Apple, Supported capabilities (iOS): https://developer.apple.com/help/account/reference/supported-capabilities-ios
- [2] Apple, Supported capabilities (watchOS): https://developer.apple.com/help/account/reference/supported-capabilities-watchos
- [3] Apple, Developer account overview (адрес https://developer.apple.com/support/compare-memberships/ перенаправляет сюда): https://developer.apple.com/help/account/basics/about-your-developer-account
- [4] Apple, Running workout sessions: https://developer.apple.com/documentation/healthkit/running-workout-sessions
- [5] Apple, WKBackgroundModes: https://developer.apple.com/documentation/bundleresources/information-property-list/wkbackgroundmodes
- [6] Apple, Configuring HealthKit access: https://developer.apple.com/documentation/xcode/configuring-healthkit-access
- [7] Apple, NSMotionUsageDescription: https://developer.apple.com/documentation/bundleresources/information-property-list/nsmotionusagedescription
- [8] Apple, Watch Connectivity: https://developer.apple.com/documentation/watchconnectivity
- [9] Apple, UIFileSharingEnabled: https://developer.apple.com/documentation/bundleresources/information-property-list/uifilesharingenabled
- [10] Apple, LSSupportsOpeningDocumentsInPlace: https://developer.apple.com/documentation/bundleresources/information-property-list/lssupportsopeningdocumentsinplace
- [11] Форум. Ответ DTS: UIBackgroundModes это свойство Info.plist, а не право в профиле, июнь 2025: https://developer.apple.com/forums/thread/786958
- [12] Форум. Ответ DTS: Personal Team, HealthKit и App Groups в приложении с часами, июнь 2026: https://developer.apple.com/forums/thread/834802
- [13] Форум. Бесплатный аккаунт, две пары «iPhone плюс часы», ошибка максимума приложений, август 2020: https://developer.apple.com/forums/thread/658196
- [14] Форум. Ответ DTS: портал только для платных, сертификаты Personal Team Xcode продлевает сам, сентябрь 2023: https://developer.apple.com/forums/thread/737307
- [15] Форум. Ответ DTS: у Personal Team существенные ограничения, август 2024: https://developer.apple.com/forums/thread/761325
- [16] Форум. Ответ DTS: App ID застрял на Personal Team, проще сменить bundle ID, август 2026: https://developer.apple.com/forums/thread/843925
- [17] Форум. Идентификатор приложения часов застрял на бесплатном аккаунте, 2020: https://developer.apple.com/forums/thread/129806
- [18] Форум. «Ненадёжный разработчик» и доверие в разделе «Приложение разработчика», 2021-2024: https://developer.apple.com/forums/thread/685271
- [19] Форум. Срок бесплатного профиля 7 дней, первый запуск на часах, 2016: https://developer.apple.com/forums/thread/62300
- [20] Apple, Provisioning profile updates: https://developer.apple.com/help/account/provisioning-profiles/provisioning-profile-updates
- [21] Apple, Running your app on simulated or physical devices: https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices
- [22] Apple, Xcode Help, Run an app on a device: https://help.apple.com/xcode/mac/current/en.lproj/dev5a825a1ca.html
- [23] Apple, Enabling Developer Mode on a device: https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device
- [24] Apple, WWDC22, Meet Developer Mode (сессия 110344): https://developer.apple.com/videos/play/wwdc2022/110344/
- [25] Apple, Managing your simulated and physical devices in Device Hub: https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub
- [26] Apple, Xcode Help, Pair a wireless device with Xcode: https://help.apple.com/xcode/mac/current/en.lproj/devbc48d1bad.html
- [27] Apple, Xcode SDK and system requirements: https://developer.apple.com/support/xcode/
- [28] Apple, Apple Watch SE (1st generation), Technical Specifications: https://support.apple.com/en-us/111862
- [29] Форум. Ответ инженера Apple: Developer Mode на часах, сопряжение с Mac, Bonjour, август 2024: https://developer.apple.com/forums/thread/760436
- [30] Форум. Нет переключателя Developer Mode на часах, 2022-2024: https://developer.apple.com/forums/thread/718634
- [31] Форум. watchOS 10.4, Xcode 16.3, macOS 15.5, нет переключателя, май 2025: https://developer.apple.com/forums/thread/785744
- [32] Форум. Xcode 16, часы не видны без Bluetooth на Mac, сентябрь 2024 и апрель 2025: https://developer.apple.com/forums/thread/764147
- [33] Форум. Зависание «Copying shared cache symbols», Xcode 16.3, май-ноябрь 2025: https://developer.apple.com/forums/thread/785104
- [34] Форум. Таймаут туннеля, Xcode 16.4, watchOS 11.2, апрель 2026: https://developer.apple.com/forums/thread/821704
- [35] Форум. Проблемы подключения часов в Xcode 26 и 27, ответы инженеров Apple, январь-сентябрь 2026: https://developer.apple.com/forums/thread/813066
- [36] Форум. Ответ DTS: профили Ad Hoc живут около года, профили разработки похоже, апрель 2026: https://developer.apple.com/forums/thread/823069
- [37] Apple, Devices overview: https://developer.apple.com/help/account/devices/devices-overview
- [38] Apple, What's included (Apple Developer Program): https://developer.apple.com/programs/whats-included/
- [39] Apple, Apple Developer Program fee waiver: https://developer.apple.com/help/account/membership/fee-waivers
- [40] Apple, iOS Developer University Program: https://developer.apple.com/support/university/
- [41] Apple, Upcoming requirements, SDK minimum requirements: https://developer.apple.com/news/upcoming-requirements/?id=02032026a
- [42] Apple, TestFlight overview (App Store Connect Help): https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview
- [43] Apple, Testing apps with TestFlight (для тестировщиков): https://developer.apple.com/testflight/testers/
- [44] Apple, CMMotionManager: https://developer.apple.com/documentation/coremotion/cmmotionmanager
