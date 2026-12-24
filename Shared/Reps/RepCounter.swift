import Foundation

/// Параметры счётчика повторений.
struct RepCounterParameters: Sendable, Equatable {
    /// Частота замеров, Гц. Фильтр считает замеры равномерными с этой частотой.
    var sampleRateHz: Double = 100
    /// Частота среза фильтра, Гц. Повторение длится 1–4 с (0,25–1 Гц), шум выше 3–5 Гц.
    var cutoffHz: Double = 1.5
    var detector: PeakDetectorParameters = .default
    /// nil: крайняя точка по упражнению (exercise.countedTurn).
    /// Другое значение только для самотеста и исследования (сравнить с неправильной точкой).
    var countedTurnOverride: BarPosition? = nil

    static let `default` = RepCounterParameters()

    /// sampleRateHz > 0, 0 < cutoffHz < sampleRateHz / 2, всё конечно, детектор верен.
    var isValid: Bool {
        sampleRateHz.isFinite && cutoffHz.isFinite
            && sampleRateHz > 0
            && cutoffHz > 0 && cutoffHz < sampleRateHz / 2
            && detector.isValid
    }
}

/// Точка сигнала, поданного в детектор горбов: время принятого замера и p·(отфильтрованное a_up), g.
struct RepSignalPoint: Sendable, Equatable {
    let time: Double
    let value: Double
}

/// Итог разбора записи подхода.
struct RepAnalysis: Sendable, Equatable {
    let count: Int
    /// Время пика каждого засчитанного горба, по возрастанию, с.
    let repTimes: [Double]
    /// Все закрытые горбы с исходами, в том числе незасчитанные.
    let humps: [Hump]
    /// Сколько замеров пропущено (плохое время, NaN, испорченный gravity).
    let skippedSampleCount: Int
}

/// Счётчик повторений: замер → вертикальное ускорение → фильтр → детектор горбов.
///
/// Один и тот же код работает на часах (по замеру 100 раз в секунду, process)
/// и при разборе записи целиком (analyze), поэтому счёт совпадает.
/// Цена на замер: одно скалярное произведение, один корень, 5 умножений фильтра,
/// несколько сравнений. Память растёт только на одно число на повторение.
struct RepCounter {
    let exercise: Exercise
    let parameters: RepCounterParameters
    /// Какую крайнюю точку считаем.
    let countedTurn: BarPosition

    private(set) var repTimes: [Double] = []
    private(set) var skippedSampleCount = 0
    /// Последняя точка сигнала детектора. nil до первого принятого замера и после reset().
    /// Пропущенный замер её не меняет. Нужна расчёту темпа (Shared/Tempo/): он смотрит
    /// на тот же сигнал, что и детектор, без второго фильтра и второй копии правил пропуска.
    private(set) var lastSignal: RepSignalPoint?

    var count: Int {
        repTimes.count
    }

    /// Детектор всегда ищет положительные горбы. У нижней точки ускорение направлено
    /// вверх (a_up > 0), у верхней вниз (a_up < 0). Поэтому при счёте верхней точки
    /// сигнал умножается на −1. Смысл получившегося сигнала: ускорение, направленное
    /// от считаемой крайней точки обратно.
    private let polarity: Double
    private var filter: ButterworthLowPass
    private var detector: PeakDetector
    /// Время последнего принятого замера.
    private var lastTime: Double?

    init(exercise: Exercise, parameters: RepCounterParameters = .default) {
        precondition(parameters.isValid, "Неверные параметры счётчика повторений")
        self.exercise = exercise
        self.parameters = parameters
        countedTurn = parameters.countedTurnOverride ?? exercise.countedTurn
        polarity = countedTurn == .bottom ? 1 : -1
        filter = ButterworthLowPass(cutoffHz: parameters.cutoffHz, sampleRateHz: parameters.sampleRateHz)
        detector = PeakDetector(parameters: parameters.detector)
    }

    /// Обрабатывает один замер. Возвращает горб, если он закрылся на этом замере
    /// (засчитанный или нет, см. outcome).
    ///
    /// Замер пропускается (skippedSampleCount + 1, фильтр не трогается), если время
    /// не конечно или не больше времени прошлого принятого замера, а также если
    /// вертикальное ускорение посчитать нельзя (NaN, испорченный gravity).
    mutating func process(_ sample: MotionSample) -> Hump? {
        guard sample.time.isFinite else {
            skippedSampleCount += 1
            return nil
        }
        if let last = lastTime, sample.time <= last {
            skippedSampleCount += 1
            return nil
        }
        guard let up = VerticalAcceleration.upward(userAcceleration: sample.userAcceleration,
                                                   gravity: sample.gravity) else {
            skippedSampleCount += 1
            return nil
        }
        lastTime = sample.time

        let filtered = filter.process(up)
        // Время повторения берётся из отметки времени замера, а не из номера замера:
        // так пропуски замеров и любое начало отсчёта не сдвигают результат.
        let signal = polarity * filtered
        lastSignal = RepSignalPoint(time: sample.time, value: signal)
        let hump = detector.process(time: sample.time, value: signal)
        record(hump)
        return hump
    }

    /// Конец подхода: закрывает открытый горб (он может оказаться последним повторением).
    mutating func finish() -> Hump? {
        let hump = detector.finish()
        record(hump)
        return hump
    }

    /// Обнуляет фильтр, детектор, времена повторений и счётчик пропусков.
    mutating func reset() {
        self = RepCounter(exercise: exercise, parameters: parameters)
    }

    /// Разбор записи целиком тем же способом, что на часах: process для каждого замера,
    /// затем finish(). Фильтр причинный (только прошлое), без двунаправленной
    /// фильтрации, чтобы результат совпадал со счётом на часах.
    static func analyze(_ samples: [MotionSample], exercise: Exercise,
                        parameters: RepCounterParameters = .default) -> RepAnalysis {
        var counter = RepCounter(exercise: exercise, parameters: parameters)
        var humps: [Hump] = []
        for sample in samples {
            if let hump = counter.process(sample) {
                humps.append(hump)
            }
        }
        if let hump = counter.finish() {
            humps.append(hump)
        }
        return RepAnalysis(count: counter.count, repTimes: counter.repTimes, humps: humps,
                           skippedSampleCount: counter.skippedSampleCount)
    }

    private mutating func record(_ hump: Hump?) {
        if let hump, hump.outcome == .counted {
            repTimes.append(hump.peakTime)
        }
    }
}
