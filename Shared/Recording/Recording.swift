import Foundation

/// Формат записи тренировки с часов.
///
/// Часы во время тренировки пишут непрерывно весь сеанс: движение запястья
/// (100 замеров в секунду), пульс, подходы и журнал событий. Один сеанс это
/// одна папка с пятью файлами:
///
///     motion.csv      движение (CMDeviceMotion)
///     heart_rate.csv  пульс (HKLiveWorkoutBuilder)
///     sets.csv        подходы с подписью пользователя
///     events.csv      журнал событий
///     meta.json       описание сеанса и список файлов, пишется последним
///
/// Код часов и iPhone сам ничего не форматирует, а только вызывает функции
/// отсюда. Так формат описан в одном месте, проверяется самотестом без Xcode
/// и одинаково читается на iPhone и в Python (pandas) на Mac.
///
/// Все типы вложены в `Recording`, чтобы их имена не столкнулись с типами
/// подсчёта повторений из параллельной ветки (`MotionSample`, `Exercise` и др.).
enum Recording {
    /// Версия формата. Меняется, только если старый разборщик прочитал бы
    /// новые файлы неправильно (новые необязательные ключи версию не меняют).
    static let formatVersion = 1

    enum FileName {
        static let motion = "motion.csv"
        static let heartRate = "heart_rate.csv"
        static let sets = "sets.csv"
        static let events = "events.csv"
        static let meta = "meta.json"
    }

    /// Число знаков после точки (обоснование в docs/defense/recording-format.md).
    enum Decimals {
        /// Время в секундах: шаг 1 мкс при интервале между замерами 10 мс.
        static let time = 6
        /// Ускорение в g и скорость вращения в рад/с: шаг 0,0001.
        static let motion = 4
        /// Пульс в ударах в минуту: шаг 0,1.
        static let bpm = 1
        /// Вес в кг: шаг 10 г, блины 1,25 и 2,5 кг вводятся точно.
        static let weight = 2
    }

    /// Коды базовых упражнений, в которых работает счётчик. Совпадают с `Exercise.rawValue` (самотест сверяет
    /// список с `Exercise.allCases`). В строках файла код остаётся строкой, а
    /// не типом `Exercise`: неизвестный код при разборе не ошибка, старые и
    /// будущие записи должны читаться.
    static let knownExerciseCodes = ["squat", "benchPress", "deadlift", "overheadPress"]

    static func isKnownExercise(_ code: String) -> Bool {
        knownExerciseCodes.contains(code)
    }

    /// Запас повторений после подхода: одно касание из трёх вариантов.
    enum RepsInReserve: String, CaseIterable, Sendable {
        case zero = "0"
        case oneOrTwo = "1-2"
        case threeOrMore = "3+"
    }

    /// Коды событий в events.csv. При разборе неизвестный код читается как есть.
    enum EventKind: String, CaseIterable, Sendable {
        case sessionStart = "session_start"
        case sessionEnd = "session_end"
        case setStart = "set_start"
        case setEnd = "set_end"
        /// Подход отменён кнопкой «Не сохранять», строки в sets.csv не будет.
        /// detail: номер подхода.
        case setDiscarded = "set_discarded"
        /// В подписи выбрано не то упражнение, с которым считал счётчик;
        /// reps_counted в sets.csv пустой, насчитанное число здесь. detail:
        /// `set=N;counted_as=<код>;counted=<число>;saved_as=<код>`; counted пустое, если
        /// подход начат как своё упражнение и счётчика не было.
        case setExerciseChanged = "set_exercise_changed"
        /// Что было задано на этот подход; сразу после set_start, только если есть план.
        /// detail: `set=3;kind=work;day=<uuid>;plan_set=2;plan_sets=3;target_reps=8;
        /// target_rir=1-2;weight=60;plan_weight=80`. У kind=warmup (разминка) и
        /// kind=extra (упражнение вне плана) только set, kind и day.
        case setPlan = "set_plan"
        /// Описание своего упражнения, один раз за сеанс, после первой его строки в sets.csv.
        /// detail: `code=<код>;equipment=dumbbell;step=2;name=<название>`. Название последним:
        /// в нём может быть `;`.
        case exerciseInfo = "exercise_info"
        /// Таймер закончил отдых. detail: `set=3;reason=pulse;rest_s=75` (или reason=time),
        /// set это подход, после которого отдыхали.
        case restEnd = "rest_end"
        /// Готовность на утро тренировки, один раз за сеанс (`ReadinessStamp`).
        /// Нужна исследованию: по весам подходов зелёный день от дня без оценки не отличить.
        /// Пишется сразу после session_start, если часы знают сегодняшнюю готовность.
        case readiness = "readiness"
        /// detail: active, inactive или background (`AppState`).
        case appState = "app_state"
        /// detail: состояние HKWorkoutSession (not_started, prepared, running,
        /// paused, stopped, ended); Shared их не проверяет.
        case workoutState = "workout_state"
        /// detail: текст ошибки, любой (экранируется по RFC 4180).
        case error = "error"
    }

    /// Состояние приложения на часах. Нужно, чтобы потом отдельно измерить
    /// частоту замеров при включённом экране и при опущенной руке.
    enum AppState: String, CaseIterable, Sendable {
        case active
        case inactive
        case background
    }

    /// Ошибки разбора файлов записи. Номер строки `line` это номер физической
    /// строки файла (заголовок = 1), с которой начинается запись.
    enum FormatError: Error, Equatable {
        /// Пустой файл: нет даже заголовка.
        case missingHeader
        case unexpectedHeader(expected: [String], found: [String])
        case wrongFieldCount(line: Int, expected: Int, found: Int)
        case invalidValue(line: Int, column: String, text: String)
        /// Кавычка открыта и не закрыта до конца файла.
        case unterminatedQuote(line: Int)
        /// Кавычка внутри поля без кавычек или символ сразу после закрывающей.
        case malformedQuotes(line: Int)
        case invalidUTF8(line: Int)
        case unsupportedFormatVersion(found: Int, supported: Int)
        /// meta.json не разобрался; внутри описание ошибки декодера.
        case invalidMeta(String)
    }

    /// Заряд батареи часов для meta.json.
    ///
    /// `WKInterfaceDevice.batteryLevel` даёт число от 0 до 1 или -1, если заряд
    /// неизвестен. Всё вне [0, 1] (в том числе -1 и NaN) превращается в nil.
    /// Округление до сотых нужно потому, что `Float` 0.85 в `Double` это
    /// 0.8500000238418579, а в meta.json хочется увидеть 0.85.
    static func normalizedBatteryLevel(_ raw: Float) -> Double? {
        // Сравнения с NaN ложны, поэтому NaN тоже не пройдёт это условие.
        guard raw >= 0, raw <= 1 else { return nil }
        return (Double(raw) * 100).rounded() / 100
    }
}
