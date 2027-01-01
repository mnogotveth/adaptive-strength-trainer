import Foundation

/// Ход тренировки на часах: состояния сеанса, подходы, подпись подхода и
/// запись пяти файлов сеанса.
///
/// Вся логика здесь, а не в коде часов, потому что код часов без Xcode не
/// собирается и не запускается, а этот код проверяется самотестом на Mac.
/// Код часов только переводит данные Apple (замер движения, пульс, нажатия,
/// заряд) в типы отсюда и показывает `Snapshot`.
///
/// Все типы вложены в `WatchFlow`, чтобы их имена не столкнулись с типами
/// готовности, темпа и корректировки веса из ветки общей логики.
enum WatchFlow {
    /// Состояние сеанса. Экран часов выбирается по нему.
    enum Phase: String, Sendable, Equatable {
        /// Тренировка не начата, файлов нет.
        case notStarted
        /// Отдых между подходами: движение пишется, повторения не считаются.
        case betweenSets
        /// Идёт подход: движение пишется и идёт в счётчик повторений.
        case inSet
        /// Подход закончен, пользователь его подписывает.
        case labeling
        /// Сеанс закрыт, файлы на диске, регистратор больше ничего не принимает.
        case finished
    }

    enum FlowError: Error, Equatable {
        /// Действие в состоянии, где оно запрещено (таблица переходов в
        /// docs/defense/watch-recording.md). Состояние и файлы не меняются.
        case invalidTransition(action: String, phase: Phase)
        /// Папка сеанса уже есть: чужие данные не затираются.
        case sessionFolderExists(path: String)
        case cannotCreateSessionFolder(path: String)
        /// Нечисловое время (uptime) у действия: строку с таким временем
        /// писатель молча выбросил бы, и подход потерялся бы.
        case invalidTime(action: String)
        /// Вес или повторения в подписи вне сетки.
        case invalidLabel(String)
        case cannotWriteMeta(String)
    }

    enum Limits {
        /// Потолок повторений на колёсике. Подходов длиннее в силовой
        /// тренировке не бывает; число взято с запасом, не из источника.
        static let maxReps = 50
    }

    /// Один замер `CMDeviceMotion` в своих типах. Значения как есть, без смены
    /// знака: вертикаль считает счётчик повторений, в файл идут сырые данные.
    struct MotionInput: Sendable, Equatable {
        /// `CMLogItem.timestamp`, с.
        var timestamp: Double
        /// g.
        var userAcceleration: Vector3
        /// g.
        var gravity: Vector3
        /// рад/с.
        var rotationRate: Vector3
    }

    /// Всё, что регистратору нужно знать в момент начала сеанса.
    struct SessionStart: Sendable {
        var sessionID: UUID
        /// Якорь времени: `Date()`.
        var date: Date
        /// Якорь времени: `ProcessInfo.systemUptime`, снят следующим вызовом.
        var systemUptime: Double
        var timeZone: TimeZone
        /// Сырой заряд `WKInterfaceDevice.batteryLevel`, -1 если неизвестен.
        var batteryLevel: Float
        var deviceModel: String?
        var osVersion: String?
        var appVersion: String?
        var requestedMotionHz: Double = 100
        /// Готовность на утро, если она известна часам: событие readiness.
        var readiness: Recording.ReadinessStamp? = nil
    }

    /// Снимок состояния для экрана. Только значения: его можно передать с
    /// очереди записи на главный поток.
    struct Snapshot: Sendable, Equatable {
        /// Пульс, которому ещё можно верить. Датчик замолчал: новых снимков не приходит, и
        /// старое число осталось бы на экране, поэтому возраст проверяет сам экран по часам.
        /// - Parameter t: «сейчас», секунды сеанса.
        func freshHeartRate(at t: Double) -> Double? {
            guard let lastHeartRateAt, t - lastHeartRateAt <= RestTimer.Rule.maxSampleAgeS else { return nil }
            return lastHeartRateBpm
        }

        var phase: Phase
        /// Номер текущего или последнего начатого подхода, 0 до первого.
        var setNumber: Int
        /// Сколько строк записано в sets.csv.
        var savedSetCount: Int
        /// Текущий счёт повторений в подходе; вне подхода и у своего упражнения 0.
        var repCount: Int
        /// Упражнение подхода, который идёт или подписывается.
        var currentExercise: TrainingExercise?
        /// Упражнение последнего сохранённого или начатого подхода:
        /// умолчание для следующего.
        var lastExercise: TrainingExercise?
        var lastHeartRateBpm: Double?
        /// Когда снят этот замер, секунды сеанса.
        var lastHeartRateAt: Double?
        /// Текст первой ошибки записи на диск, если она была.
        var writeFailure: String?
        /// Итог темпа последнего подхода: slowing или strongSlowing. Заполнен только после
        /// сохранения подписи и до начала следующего подхода: увидев «темп падал», человек
        /// мог бы иначе отметить запас, а отметка это эталон исследования.
        var lastSetTempo: TempoLevel? = nil
        /// Отдых после последнего подхода: идёт (end == nil) или закончился.
        var rest: RestState? = nil
        /// Пульс с начала этого отдыха для линии на экране; есть, только пока есть `rest`.
        var restPulse: RestPulseTrace? = nil
        /// Начало идущего подхода, секунды от начала сеанса; вне подхода nil. По нему экран
        /// показывает время подхода там, где повторения не считаются.
        var setStartedAt: Double? = nil
    }

    /// Итог сеанса для экрана «Запись сохранена».
    struct SessionSummary: Sendable, Equatable {
        var folderName: String
        var folderURL: URL
        /// Строк в sets.csv.
        var setCount: Int
        /// Конец минус начало по шкале uptime, с.
        var durationS: Double
        /// Сумма размеров CSV из meta.files, байт.
        var totalBytes: Int
        var meanMotionRateHz: Double?
        var writeFailure: String?
    }
}
