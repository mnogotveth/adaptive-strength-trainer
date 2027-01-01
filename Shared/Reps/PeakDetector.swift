import Foundation

/// Параметры детектора горбов. Все пороги в g, как ускорение в Core Motion.
///
/// Значения по умолчанию обоснованы теорией и синтетикой
/// (docs/defense/rep-counting.md).
/// Окончательно их настраивают по реальным записям в исследовательской части.
struct PeakDetectorParameters: Sendable, Equatable {
    /// Горб начинается, когда сигнал выше этого. Медленная концентрика приседа 3 с
    /// даёт 0,036 g; шум после фильтра около 0,0018 g.
    var enterThreshold: Double = 0.03
    /// Горб заканчивается, когда сигнал ниже этого (гистерезис): дрожание сигнала
    /// около порога входа не дробит один горб на несколько.
    var exitThreshold: Double = 0.01
    /// Насколько глубоко сигнал должен уйти в минус, чтобы засчитать разворот
    /// движения (перевзвод). Выше эха фильтра после торможения и выше шума.
    var rearmThreshold: Double = 0.02
    /// Доля от последнего лепестка противоположного знака. Защищает от эха фильтра:
    /// после сильного горба фильтр даёт обратный выброс до 4,3 % его высоты.
    /// Действует только referenceHoldTime после закрытия лепестка.
    var relativeThreshold: Double = 0.25
    /// Сколько после закрытия лепестка действует относительный порог, с.
    /// Полуволна эха фильтра длится 0,47 с, дольше защищаться не от чего. Без срока
    /// один рывок около 1 g глушил бы обычные повторения 0,1 g до конца подхода.
    var referenceHoldTime: Double = 1.0
    /// Два засчитанных повторения не ближе этого, с. Страховка на случай,
    /// если между половинами одного разворота случайно оказался провал.
    var minInterval: Double = 0.6
    /// false выключает перевзвод: получается классический счётчик
    /// (гистерезис и минимальный интервал). Только для сравнения в самотесте и исследовании.
    var requiresRearm: Bool = true

    static let `default` = PeakDetectorParameters()

    /// Все числа конечны; enterThreshold > exitThreshold ≥ 0; rearmThreshold > exitThreshold;
    /// 0 ≤ relativeThreshold < 1; referenceHoldTime > 0; minInterval ≥ 0.
    var isValid: Bool {
        let numbers = [enterThreshold, exitThreshold, rearmThreshold, relativeThreshold,
                       referenceHoldTime, minInterval]
        guard numbers.allSatisfy({ $0.isFinite }) else { return false }
        return enterThreshold > exitThreshold
            && exitThreshold >= 0
            && rearmThreshold > exitThreshold
            && relativeThreshold >= 0 && relativeThreshold < 1
            && referenceHoldTime > 0
            && minInterval >= 0
    }
}

/// Что детектор решил про закрывшийся горб.
enum HumpOutcome: Sendable, Equatable {
    /// Засчитан как повторение.
    case counted
    /// Перед горбом не было разворота (провала): это продолжение того же повторения
    /// (например, разгон после паузы в нижней точке) или движение до первого повторения.
    case notRearmed
    /// Слишком близко к прошлому засчитанному повторению (меньше minInterval).
    case tooSoon
}

/// Закрытый положительный лепесток сигнала («горб»).
struct Hump: Sendable, Equatable {
    /// Время первого отсчёта выше порога входа, с.
    let startTime: Double
    /// Время отсчёта с наибольшим значением (первого из равных), с.
    let peakTime: Double
    /// Наибольшее значение, g (> 0).
    let peakValue: Double
    /// Время отсчёта ниже порога выхода, или последнего отсчёта при finish(), с.
    let endTime: Double
    let outcome: HumpOutcome
}

/// Ищет в уже отфильтрованном сигнале положительные горбы и решает, какие из них повторения.
///
/// Детектор следит за лепестками обоих знаков с гистерезисом. Положительный лепесток
/// («горб»): кандидат в повторение. Отрицательный («провал») означает, что движение
/// развернулось обратно, и следующий горб можно засчитать (перевзвод).
///
/// Детектор ничего не знает об упражнениях и датчиках: на вход только время и число.
/// Поэтому его можно проверить вручную построенными последовательностями.
/// На часах вызывается по разу на замер, память постоянная.
struct PeakDetector {
    let parameters: PeakDetectorParameters

    /// Наибольший вклад одного отсчёта в возраст опоры, с. При пропаже замеров фильтр
    /// стоит на месте, и эхо приходит уже после разрыва: простая разность времён
    /// сняла бы защиту раньше него.
    private static let maxAgeStep = 0.1

    /// Сколько повторений засчитано.
    private(set) var count = 0

    private enum Phase {
        case idle, positive, negative
    }

    private var phase = Phase.idle
    /// Был ли разворот (провал) после прошлого горба. В начале false: первому повторению
    /// провал даёт сам уход от стартового положения, а горб до него (например, подъём
    /// грифа со стоек) не засчитывается.
    private var rearmed = false
    /// Высота последнего закрытого горба и глубина последнего закрытого провала:
    /// опора для относительного порога, пока не кончился её срок (referenceHoldTime).
    private var lastPositivePeak = 0.0
    private var lastNegativeDepth = 0.0
    /// Сколько прошло с закрытия этого горба и этого провала, с.
    private var positiveReferenceAge = 0.0
    private var negativeReferenceAge = 0.0
    // Текущий открытый горб.
    private var humpStartTime = 0.0
    private var humpPeakTime = 0.0
    private var humpPeakValue = 0.0
    // Текущий открытый провал.
    private var dipDepth = 0.0
    /// Время последнего принятого отсчёта.
    private var lastTime: Double?
    /// Время пика последнего засчитанного повторения.
    private var lastCountedTime: Double?

    init(parameters: PeakDetectorParameters = .default) {
        precondition(parameters.isValid, "Неверные параметры детектора горбов")
        self.parameters = parameters
    }

    /// Обрабатывает один отсчёт. Возвращает горб, если он закрылся на этом отсчёте.
    ///
    /// Отсчёт с NaN или бесконечностью, а также с временем не позже предыдущего
    /// принятого отсчёта игнорируется целиком: состояние не меняется.
    mutating func process(time t: Double, value v: Double) -> Hump? {
        guard t.isFinite, v.isFinite else { return nil }
        if let last = lastTime {
            guard t > last else { return nil }
            let step = min(t - last, Self.maxAgeStep)
            positiveReferenceAge += step
            negativeReferenceAge += step
        }
        lastTime = t

        var closed: Hump?
        switch phase {
        case .positive:
            // Строго больше: из равных значений пиком остаётся первое.
            if v > humpPeakValue {
                humpPeakTime = t
                humpPeakValue = v
            }
            guard v < parameters.exitThreshold else { return nil }
            closed = closeHump(endTime: t)
            phase = .idle
        case .negative:
            dipDepth = max(dipDepth, -v)
            guard v > -parameters.exitThreshold else { return nil }
            closeDip()
            phase = .idle
        case .idle:
            break
        }

        // Сюда попадаем в фазе idle, в том числе тем же отсчётом, что закрыл лепесток:
        // скачок 0,1 → −0,1 закрывает горб и сразу открывает провал.
        startLobeIfNeeded(time: t, value: v)
        return closed
    }

    /// Конец записи. Если горб открыт, закрывает его временем последнего принятого
    /// отсчёта и возвращает. Если открыт провал, закрывает его. После этого детектор
    /// в фазе idle и может принимать отсчёты дальше.
    mutating func finish() -> Hump? {
        switch phase {
        case .positive:
            phase = .idle
            return closeHump(endTime: lastTime ?? humpPeakTime)
        case .negative:
            closeDip()
            phase = .idle
            return nil
        case .idle:
            return nil
        }
    }

    /// Возвращает детектор в начальное состояние с теми же параметрами.
    mutating func reset() {
        self = PeakDetector(parameters: parameters)
    }

    /// Вся запись сразу: process для каждого отсчёта, затем finish().
    /// Результат тот же, что при поотсчётной обработке новым детектором.
    static func detect(times: [Double], values: [Double],
                       parameters: PeakDetectorParameters = .default) -> [Hump] {
        precondition(times.count == values.count, "Число отметок времени и значений должно совпадать")
        var detector = PeakDetector(parameters: parameters)
        var humps: [Hump] = []
        for (t, v) in zip(times, values) {
            if let hump = detector.process(time: t, value: v) {
                humps.append(hump)
            }
        }
        if let hump = detector.finish() {
            humps.append(hump)
        }
        return humps
    }

    // MARK: - Внутреннее

    /// Фаза idle: не начинается ли новый лепесток. Все сравнения строгие:
    /// значение, равное порогу, порог не переходит.
    private mutating func startLobeIfNeeded(time t: Double, value v: Double) {
        // Опора старше срока не действует: остаётся только абсолютный порог.
        let dipReference = negativeReferenceAge <= parameters.referenceHoldTime ? lastNegativeDepth : 0
        let humpReference = positiveReferenceAge <= parameters.referenceHoldTime ? lastPositivePeak : 0
        let humpThreshold = max(parameters.enterThreshold, parameters.relativeThreshold * dipReference)
        let dipThreshold = max(parameters.rearmThreshold, parameters.relativeThreshold * humpReference)
        if v > humpThreshold {
            phase = .positive
            humpStartTime = t
            humpPeakTime = t
            humpPeakValue = v
        } else if v < -dipThreshold {
            phase = .negative
            dipDepth = -v
            rearmed = true
        }
    }

    /// Провал закрылся: его глубина становится опорой, срок опоры начинается заново.
    private mutating func closeDip() {
        lastNegativeDepth = dipDepth
        negativeReferenceAge = 0
    }

    /// Решение по закрывшемуся горбу.
    private mutating func closeHump(endTime: Double) -> Hump {
        let outcome: HumpOutcome
        if parameters.requiresRearm && !rearmed {
            // Без разворота перед ним это продолжение того же повторения
            // (оставляем первый горб, счёт на экране только растёт).
            outcome = .notRearmed
        } else if let last = lastCountedTime, humpPeakTime - last < parameters.minInterval {
            outcome = .tooSoon
        } else {
            outcome = .counted
            count += 1
            lastCountedTime = humpPeakTime
        }
        rearmed = false
        lastPositivePeak = humpPeakValue
        positiveReferenceAge = 0
        return Hump(startTime: humpStartTime, peakTime: humpPeakTime, peakValue: humpPeakValue,
                    endTime: endTime, outcome: outcome)
    }
}
