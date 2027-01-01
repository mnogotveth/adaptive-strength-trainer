# Тренер: адаптивные силовые тренировки по данным Apple Watch

Дипломный проект «Разработка системы адаптивного планирования силовых тренировок на основе данных датчиков смарт-часов».

Приложение-тренер для iPhone и Apple Watch. Утром оно оценивает восстановление по вариабельности пульса, пульсу покоя и сну. В зале часы считают повторения, следят за темпом и отдыхом. После каждого подхода система подстраивает вес: на следующий подход и на следующую тренировку.

<p align="center">
  <img src="docs/images/phone-today.png" width="31%" alt="iPhone, «Сегодня»: зона готовности, показатели и график">
  <img src="docs/images/phone-progress.png" width="31%" alt="iPhone, «Прогресс»: рабочий вес по дням">
  <img src="docs/images/phone-program.png" width="31%" alt="iPhone, «Программа»: дни, подходы, повторения и веса">
</p>
<p align="center">
  <img src="docs/images/watch-start.png" width="22%" alt="Часы, старт: облегчённый день и причина">
  <img src="docs/images/watch-set.png" width="22%" alt="Часы, подход: счёт повторений и пульс">
  <img src="docs/images/watch-label.png" width="22%" alt="Часы, после подхода: вес, повторения, запас">
  <img src="docs/images/watch-rest.png" width="22%" alt="Часы, отдых: таймер, линия пульса, следующий вес">
</p>
<p align="center"><sub>Снимки из симулятора, данные демонстрационные.</sub></p>

## Что умеет

| Часть | Как работает | Подробно |
|---|---|---|
| Готовность утром | RMSSD по межударным интервалам из HealthKit, среднее за 7 дней против личной нормы за 30 дней, поправки на пульс покоя и сон. Итог: зелёная, жёлтая или красная зона и множитель веса | [readiness.md](docs/defense/readiness.md), [rmssd.md](docs/defense/rmssd.md) |
| Счёт повторений | Вертикальное ускорение запястья, фильтр Баттерворта 2-го порядка 1,5 Гц, детектор горбов с гистерезисом. Присед, жим лёжа, становая тяга, жим стоя | [rep-counting.md](docs/defense/rep-counting.md), [butterworth-filter.md](docs/defense/butterworth-filter.md) |
| Темп | Замедление по интервалам между повторениями | [tempo.md](docs/defense/tempo.md) |
| Отдых | Время по рекомендациям ACSM, внутри диапазона решает восстановление пульса | [watch-guidance.md](docs/defense/watch-guidance.md) |
| Подбор веса | Одно касание после подхода: запас повторений 0, 1-2 или 3+. По нему меняется вес следующего подхода и план, шаг 2,5 кг | [load-adjustment.md](docs/defense/load-adjustment.md), [plan-update.md](docs/defense/plan-update.md) |
| Запись датчиков | Движение 100 Гц, пульс, подходы и события в CSV для исследования | [recording-format.md](docs/defense/recording-format.md) |
| Исследование | Одна команда читает записи и пишет отчёт: можно ли по темпу и пульсу предсказать запас повторений, связана ли готовность с результатом, точность счёта. Мало данных: вывода нет | [research-analysis.md](docs/defense/research-analysis.md) |
| Каталог | 30 упражнений с техникой и свои упражнения | [exercise-catalog.md](docs/defense/exercise-catalog.md) |

## Как устроено

```mermaid
flowchart LR
    W[Датчики Apple Watch] -->|сон, пульс, HRV| H[(HealthKit)]
    H --> P[iPhone: готовность и план дня]
    P -->|план с весами| T[Часы: счёт, темп, отдых]
    W -->|движение 100 Гц, пульс| T
    T -->|запись тренировки| P
```

Вся логика лежит в `Shared/` на чистом Swift и не зависит от Apple-фреймворков, поэтому её можно проверить без часов и телефона. Экраны и датчики подключены к ней снаружи.

| Папка | Что внутри |
|---|---|
| [`Shared/`](Shared) | общая логика: готовность, счёт повторений, темп, вес, программа, формат записи |
| [`Watch/`](Watch) | приложение для Apple Watch (watchOS 10+) |
| [`iOS/`](iOS) | приложение для iPhone (iOS 17+) |
| [`Research/`](Research) | расчёты для исследовательской части, запускаются на Mac |
| [`SelfTest/`](SelfTest) | самотест общей логики и расчётов |
| [`docs/defense/`](docs/defense) | объяснение каждой части: как работает, почему так, как проверено |
| [`docs/research/`](docs/research) | источники: статьи, документация Apple, лицензии |
| [`scripts/`](scripts) | самотест, расчёты, проверка приложений, установка на часы |

## Запуск

Нужны macOS с Xcode 16.4 и [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.48+.

Самотест (3354 проверки, ни часы, ни телефон не нужны):

```bash
./scripts/selftest.sh
```

Расчёты для исследования, на искусственных данных или по папке с записями:

```bash
./scripts/research.sh --demo
./scripts/research.sh ПАПКА
```

Приложения:

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig   # вписать свой Team ID
xcodegen generate
open Trainer.xcodeproj
```

Бесплатного Apple ID достаточно, но приложение придётся переустанавливать раз в 7 дней. Порядок первой сборки описан в [apps-setup.md](docs/defense/apps-setup.md), установка на часы в [watch-install.html](docs/guides/watch-install.html).

## Состояние

Приложения собраны, установлены на iPhone 15 и Apple Watch SE 1-го поколения, первые записи с часов получены. Точность счёта и порогов на настоящих тренировках ещё не измерена. Что проверено на устройствах, а что нет: [docs/STATUS.md](docs/STATUS.md).

Приложение не медицинское: зоны готовности это подсказка для тренировки, а не диагноз.
