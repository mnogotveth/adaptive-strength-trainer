# Источники техники упражнений

Проверено 2026-12-23 по страницам проектов. Нужно для каталога (`Shared/Catalog/`), объяснение: `docs/defense/exercise-catalog.md`.

## Лицензии

| База | Что | Лицензия | Где написано |
|---|---|---|---|
| free-exercise-db | данные упражнений (JSON) | The Unlicense, общественное достояние | [README](https://github.com/yuhonas/free-exercise-db) |
| free-exercise-db | картинки | **не ясна** | там же: авторы просят не считать картинки общественным достоянием и проверять права. В [обсуждении 13](https://github.com/yuhonas/free-exercise-db/issues/13) один из участников предполагает, что часть снимков с ExRx.net |
| wger | данные упражнений | Creative Commons, у каждой записи своя (в просмотренных записях CC BY-SA 3.0 и 4.0) | [README](https://github.com/wger-project/wger), [список лицензий](https://wger.de/api/v2/license/?format=json) |
| wger | код | AGPL-3.0 или новее | README |

Что из этого следует:

- Данные free-exercise-db можно использовать без условий. Ссылку на источник всё равно показываем.
- Картинки брать нельзя, пока права не выяснены. В приложении их нет, файлы не скачивались.
- [CC BY-SA](https://creativecommons.org/licenses/by-sa/4.0/deed.en) требует назвать автора и выложить переработку под той же лицензией. Тексты wger мы поэтому не брали и не перерабатывали.

## Что взято

Все 30 упражнений каталога (4 базовых и 26 остальных) есть в free-exercise-db: запись каждого была открыта. Оттуда взяты основные и помогающие мышцы и порядок движения. Русские тексты написаны заново, это не перевод. wger использована только для сверки лицензий.

Что не из базы:

- **Частые ошибки.** Отдельного поля для них в базе нет. Большая часть это указания из техники наоборот («корпус неподвижен» превращается в «корпус раскачивается»). Остальное общеизвестные замечания, отдельного источника у них нет.
- **Шаг веса и вес грифа.** Выбор: шаг 1 кг у разведений и сгибаний с гантелями, гриф 10 кг у сгибаний со штангой и французского жима.
- **Снаряд.** В базе есть отдельный вид «блок» (cable), у нас он записан как тренажёр: вес там тоже читают с плиток.

Записи прочитаны через программу, которая пересказывает страницу, а не побуквенно. Тексты техники тренером не проверены.

## Упражнения

| В приложении | Запись | Основные мышцы |
|---|---|---|
| Присед | [Barbell_Squat](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Barbell_Squat.json) | quadriceps |
| Жим лёжа | [Barbell_Bench_Press_-_Medium_Grip](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Barbell_Bench_Press_-_Medium_Grip.json) | chest |
| Становая тяга | [Barbell_Deadlift](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Barbell_Deadlift.json) | hamstrings, glutes, quadriceps |
| Жим стоя | [Standing_Military_Press](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Standing_Military_Press.json) | shoulders |
| Присед со штангой на груди | [Front_Barbell_Squat](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Front_Barbell_Squat.json) | quadriceps |
| Жим ногами | [Leg_Press](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Leg_Press.json) | quadriceps |
| Разгибание ног в тренажёре | [Leg_Extensions](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Leg_Extensions.json) | quadriceps |
| Сгибание ног лёжа | [Lying_Leg_Curls](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Lying_Leg_Curls.json) | hamstrings |
| Выпады с гантелями | [Dumbbell_Lunges](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Dumbbell_Lunges.json) | quadriceps |
| Румынская тяга | [Romanian_Deadlift](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Romanian_Deadlift.json) | hamstrings |
| Ягодичный мост со штангой | [Barbell_Hip_Thrust](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Barbell_Hip_Thrust.json) | glutes |
| Подъём на носки стоя | [Standing_Calf_Raises](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Standing_Calf_Raises.json) | calves |
| Подтягивания | [Pullups](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Pullups.json) | lats |
| Тяга верхнего блока | [Wide-Grip_Lat_Pulldown](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Wide-Grip_Lat_Pulldown.json) | lats |
| Тяга штанги в наклоне | [Bent_Over_Barbell_Row](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Bent_Over_Barbell_Row.json) | middle back |
| Тяга нижнего блока сидя | [Seated_Cable_Rows](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Seated_Cable_Rows.json) | middle back |
| Тяга гантели одной рукой | [One-Arm_Dumbbell_Row](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/One-Arm_Dumbbell_Row.json) | middle back |
| Гиперэкстензия | [Hyperextensions_Back_Extensions](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Hyperextensions_Back_Extensions.json) | lower back |
| Жим гантелей лёжа | [Dumbbell_Bench_Press](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Dumbbell_Bench_Press.json) | chest |
| Жим штанги на наклонной скамье | [Barbell_Incline_Bench_Press_-_Medium_Grip](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Barbell_Incline_Bench_Press_-_Medium_Grip.json) | chest |
| Отжимания на брусьях | [Dips_-_Chest_Version](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Dips_-_Chest_Version.json) | chest |
| Отжимания от пола | [Pushups](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Pushups.json) | chest |
| Жим гантелей сидя | [Dumbbell_Shoulder_Press](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Dumbbell_Shoulder_Press.json) | shoulders |
| Разведение гантелей в стороны | [Side_Lateral_Raise](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Side_Lateral_Raise.json) | shoulders |
| Сгибание рук со штангой | [Barbell_Curl](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Barbell_Curl.json) | biceps |
| Сгибания с гантелями | [Dumbbell_Bicep_Curl](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Dumbbell_Bicep_Curl.json) | biceps |
| Разгибание рук на блоке | [Triceps_Pushdown](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Triceps_Pushdown.json) | triceps |
| Французский жим лёжа | [Lying_Triceps_Press](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Lying_Triceps_Press.json) | triceps |
| Подъём ног в висе | [Hanging_Leg_Raise](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Hanging_Leg_Raise.json) | abdominals |
| Скручивания на блоке | [Cable_Crunch](https://github.com/yuhonas/free-exercise-db/blob/main/exercises/Cable_Crunch.json) | abdominals |
