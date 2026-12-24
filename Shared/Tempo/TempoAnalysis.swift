import Foundation

/// Параметры расчёта темпа. Пороги замедления: наш выбор по обзору литературы
/// (docs/research/tempo-and-load.md, «Что это значит для кода»), по записям будут уточняться.
struct TempoParameters: Sendable, Equatable {
    /// Абсолютный порог трекера пиков скорости, g. Равен порогу перевзвода детектора
    /// горбов: 11 σ шума после фильтра (0,0018 g).
    var speedPeakThreshold: Double = 0.02
    /// Относительный порог взвода: доля огибающей противоположного знака.
    /// Эхо фильтра после сильного лепестка до 4,34 % его высоты, 25 % с запасом выше.
    var relativeThreshold: Double = 0.25
    /// Постоянная забывания огибающей, с. Эхо длится меньше 0,5 с, защита держится 1,75 с;
    /// толчок в 10 раз сильнее повторений забывается примерно за 0,9 с.
    var envelopeTimeConstant: Double = 1.0
    /// Наибольшее время от пересечения нуля до его подтверждения, с, при котором отметка
    /// считается обычной. Позже: поздняя отметка (lateMarkCount), её время может быть
    /// неверным. Откуда 1,5 с. Верное пересечение (середина опускания длиной T): лепесток
    /// торможения достигает порога h не позже своей вершины, через T/4 после пересечения;
    /// при ходе до 0,6 м он вообще достигает h только при T ≤ 4,4 с, то есть не позже 1,1 с.
    /// Ложное пересечение (в паузе перед слабым опусканием) подтверждается, когда лепесток
    /// торможения впервые превысил h: между T/2 и 3T/4 от начала опускания. Нижняя граница
    /// T/2: при T = 3,2 с это 1,6 с, расчётный запас до порога всего 0,1 с. Фактические
    /// задержки на синтетике печатает самотест (docs/defense/tempo.md, раздел 5). Порог
    /// наш выбор, проверить на записях.
    ///
    /// Признак ловит только событие, подтверждённое следующей фазой. Ложное событие от эха
    /// фильтра после резкого подъёма подтверждается сразу и поздним не считается
    /// (docs/defense/tempo.md, ограничения).
    var maxConfirmationDelay: Double = 1.5
    /// Границы уровней замедления, доли: меньше slowingThreshold темп ровный,
    /// от strongThreshold замедление сильное.
    var slowingThreshold: Double = 0.10
    var strongThreshold: Double = 0.25
    /// Интервал с замедлением не меньше этого считается разрывом (пауза или пропущенное
    /// повторение), а не замедлением.
    var gapThreshold: Double = 0.90

    static let `default` = TempoParameters()

    /// Всё конечно; speedPeakThreshold > 0; 0 ≤ relativeThreshold < 1;
    /// envelopeTimeConstant > 0; maxConfirmationDelay > 0;
    /// 0 < slowingThreshold < strongThreshold < gapThreshold.
    var isValid: Bool {
        let numbers = [speedPeakThreshold, relativeThreshold, envelopeTimeConstant,
                       maxConfirmationDelay,
                       slowingThreshold, strongThreshold, gapThreshold]
        guard numbers.allSatisfy({ $0.isFinite }) else { return false }
        return speedPeakThreshold > 0
            && relativeThreshold >= 0 && relativeThreshold < 1
            && envelopeTimeConstant > 0
            && maxConfirmationDelay > 0
            && slowingThreshold > 0
            && slowingThreshold < strongThreshold
            && strongThreshold < gapThreshold
    }
}

/// Уровень замедления темпа.
enum TempoLevel: String, Sendable, CaseIterable {
    /// Темп ровный: интервал длиннее опорного меньше чем на slowingThreshold.
    case steady
    /// Заметное замедление.
    case slowing
    /// Сильное замедление: вероятно, отказ близко. Это подсказка, вес по ней не меняем.
    case strongSlowing
}

/// Интервал между отметками соседних повторений.
struct TempoInterval: Sendable, Equatable {
    /// Длина, с (> 0).
    let duration: Double
    /// Замедление относительно опоры, доля (0,25 = на 25 % длиннее). nil, пока нет опоры.
    let slowdown: Double?
    /// Разрыв: пауза или пропущенное повторение. false, пока нет опоры.
    let isGap: Bool
    /// nil, если нет опоры или это разрыв.
    let level: TempoLevel?
}

/// Темп подхода: интервалы, опора, замедление и итог.
struct TempoAnalysis: Sendable, Equatable {
    /// Сколько отметок принято (столько повторений видит расчёт темпа).
    let repCount: Int
    /// Сколько отметок отброшено (не число, повтор или откат времени).
    let droppedMarkCount: Int
    let intervals: [TempoInterval]
    /// Опорный интервал, с: самый короткий из первых двух. nil при 1 и 2 повторениях.
    let referenceInterval: Double?
    /// Замедление последнего интервала, не являющегося разрывом.
    let lastSlowdown: Double?
    /// Среднее замедление двух последних интервалов без разрывов.
    let lastTwoMeanSlowdown: Double?
    /// Подтверждённый уровень: по меньшему замедлению из двух последних интервалов
    /// без разрывов. Его показывает экран часов. nil, если таких интервалов меньше двух.
    let confirmedLevel: TempoLevel?
    let gapCount: Int

    /// true, если фактическое число повторений (после правки колёсиком) равно найденному.
    ///
    /// Для добавленных вручную повторений времён нет. Если счёт поправлен, в интервалах
    /// есть пропуск или лишнее повторение, и темп такого подхода ненадёжен: в исследовании
    /// он помечается, подсказка по темпу после подхода не показывается.
    func agrees(withActualReps actual: Int) -> Bool {
        actual == repCount
    }
}

/// Интервалы, опора и замедление по отметкам повторений. Чистая функция: одна и та же
/// для экрана часов (по мере прихода повторений) и для разбора записи.
enum TempoAnalyzer {
    static func analyze(marks: [Double], parameters: TempoParameters = .default) -> TempoAnalysis {
        precondition(parameters.isValid, "Неверные параметры темпа")

        // 1. Очистка: время должно быть числом и строго расти.
        var accepted: [Double] = []
        accepted.reserveCapacity(marks.count)
        for mark in marks {
            guard mark.isFinite else { continue }
            if let last = accepted.last, mark <= last { continue }
            accepted.append(mark)
        }
        let dropped = marks.count - accepted.count

        // 2. Интервалы между соседними отметками.
        var durations: [Double] = []
        if accepted.count > 1 {
            for i in 1..<accepted.count {
                durations.append(accepted[i] - accepted[i - 1])
            }
        }

        // 3. Опора: самый короткий из первых двух интервалов. Не первый: первое повторение
        // часто не самое быстрое (García-Ramos 2021, Jukic 2023a в tempo-and-load.md).
        guard durations.count >= 2 else {
            let intervals = durations.map {
                TempoInterval(duration: $0, slowdown: nil, isGap: false, level: nil)
            }
            return TempoAnalysis(repCount: accepted.count, droppedMarkCount: dropped, intervals: intervals,
                                 referenceInterval: nil, lastSlowdown: nil, lastTwoMeanSlowdown: nil,
                                 confirmedLevel: nil, gapCount: 0)
        }
        let reference = min(durations[0], durations[1])

        // 4–6. Замедление, разрывы, уровни.
        var intervals: [TempoInterval] = []
        intervals.reserveCapacity(durations.count)
        // Замедления интервалов без разрывов, по порядку.
        var steadySlowdowns: [Double] = []
        var gapCount = 0
        for duration in durations {
            let slowdown = duration / reference - 1
            // Разрыв это пауза (отдых у старта, перехват) или пропущенное повторение.
            // В итог он не идёт: это не усталость.
            let isGap = slowdown >= parameters.gapThreshold
            if isGap {
                gapCount += 1
            } else {
                steadySlowdowns.append(slowdown)
            }
            intervals.append(TempoInterval(duration: duration, slowdown: slowdown, isGap: isGap,
                                           level: isGap ? nil : level(slowdown, parameters)))
        }

        // 7. Итог. Правило «два подряд»: уровень берётся по меньшему из двух последних
        // замедлений, поэтому один длинный интервал (лишний вдох) признак не поднимает.
        let last = steadySlowdowns.last
        var lastTwoMean: Double?
        var confirmed: TempoLevel?
        if steadySlowdowns.count >= 2 {
            let previous = steadySlowdowns[steadySlowdowns.count - 2]
            let latest = steadySlowdowns[steadySlowdowns.count - 1]
            lastTwoMean = (previous + latest) / 2
            confirmed = level(min(previous, latest), parameters)
        }
        return TempoAnalysis(repCount: accepted.count, droppedMarkCount: dropped, intervals: intervals,
                             referenceInterval: reference, lastSlowdown: last,
                             lastTwoMeanSlowdown: lastTwoMean, confirmedLevel: confirmed, gapCount: gapCount)
    }

    /// Уровень по замедлению. Границы включительно снизу.
    private static func level(_ slowdown: Double, _ parameters: TempoParameters) -> TempoLevel {
        if slowdown >= parameters.strongThreshold { return .strongSlowing }
        if slowdown >= parameters.slowingThreshold { return .slowing }
        return .steady
    }
}
