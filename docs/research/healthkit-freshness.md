# Свежесть данных HealthKit: факты

Дата проверки: 2026-12-24. Используется в шаге 118 и в `docs/defense/readiness-screen.md`.

| Факт | Источник | Надёжность |
|---|---|---|
| Запрос с якорем в режиме последовательности первым ответом отдаёт то, что уже есть, а дальше сообщает об изменениях по мере появления | [HKAnchoredObjectQueryDescriptor](https://developer.apple.com/documentation/healthkit/hkanchoredobjectquerydescriptor) | документация, на iPhone не проверено |
| Пока приложение на экране, изменения приходят и без фоновой доставки. Для фона нужно право `com.apple.developer.healthkit.background-delivery` | [Executing Observer Queries](https://developer.apple.com/documentation/healthkit/executing-observer-queries), [enableBackgroundDelivery](https://developer.apple.com/documentation/healthkit/hkhealthstore/enablebackgrounddelivery(for:frequency:withcompletion:)) | документация |
| Право на фоновую доставку есть в профилях бесплатной команды на этом Mac (выпущены 22.12.2026) | разбор профилей командой `security cms -D` | видно в профиле; сборка с этим правом не пробовалась |
| Синхронизация хранилищ часов и iPhone не мгновенная, ускорить её нельзя | [форум Apple, тема 780012](https://developer.apple.com/forums/thread/780012) | только по выдаче поиска, тема не открылась |
| Доступ к данным о здоровье пропадает через 10 минут после блокировки и возвращается при разблокировке | [Apple Platform Security](https://support.apple.com/guide/security/sec88be9900f/web) | документация |
| Приложение не узнаёт, что чтение запрещено: данных для него просто нет | [Protecting user privacy](https://developer.apple.com/documentation/healthkit/protecting-user-privacy) | документация |
| Пульс покоя уточняется в течение дня: ранние образцы система может заменить | [restingHeartRate](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/restingheartrate) | документация |
| На watchOS 10 для данных о сне часы должны следить за сном не меньше 4 часов за ночь, нужен включённый режим «Сон» | [руководство watchOS 10](https://support.apple.com/guide/watch/track-your-sleep-apd830528336/10.0/watchos/10.0) | документация |

## Не подтверждено

- За сколько сон и вариабельность доходят от SE 1-го поколения до iPhone. Измерить: отчёт «Здоровье» сразу после подъёма и через час.
- Отдаёт ли запрос с якорем изменения сразу после синхронизации и продолжает ли работать после возврата приложения. Поэтому слежение запускается заново при каждом возврате, а возврат ещё и сам проверяет возраст итога.

## Источники образцов (01.01.2027)

| Факт | Источник | Надёжность |
|---|---|---|
| У часов `bundleIdentifier` вида `com.apple.health.<UUID>`, `productType` вида `Watch6,1` | [форум Apple, тема 799882](https://developer.apple.com/forums/thread/799882) и соседние, по выдержкам поиска | один пример с форума, не документация |
| `productType` бывает nil у старых образцов | [HKSourceRevision.productType](https://developer.apple.com/documentation/healthkit/hksourcerevision/producttype) | документация |
| Ручной ввод помечен ключом `HKMetadataKeyWasUserEntered` | [документация](https://developer.apple.com/documentation/HealthKit/HKMetadataKeyWasUserEntered) | документация; мы ключ не читаем |
| Ручной ввод приходит от `com.apple.Health` | нет | не подтверждено, сверить на iPhone |
