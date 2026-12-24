import Foundation

/// Момент наибольшей скорости фазы движения: ускорение меняет знак
/// (разгон сменяется торможением).
enum SpeedPeakEvent: Sendable, Equatable {
    /// Наибольшая скорость ухода от старта: пересечение нуля снизу вверх, с.
    case departure(time: Double)
    /// Наибольшая скорость возврата к старту: пересечение нуля сверху вниз, с.
    case returning(time: Double)
}

/// Ищет в сигнале детектора s = p·(отфильтрованное a_up) пересечения нуля между двумя
/// сильными лепестками разного знака. Такое пересечение: середина фазы движения.
///
/// Зачем отдельный трекер. Время пика горба прыгает между торможением одной фазы и
/// разгоном следующей (docs/defense/rep-counting.md, ограничение 9), и интервалы по нему
/// ошибаются на десятки процентов. Пересечение нуля в середине опускания крутое и не
/// зависит от паузы в дальней точке и от скорости подъёма. Счёт остаётся за PeakDetector,
/// трекер даёт только время.
///
/// Об упражнениях и датчиках трекер не знает: на вход время и число, поэтому его можно
/// проверить построенными вручную последовательностями. Память постоянная.
struct SpeedPeakTracker: Sendable {
    let parameters: TempoParameters

    /// Прошлый принятый отсчёт.
    private var previous: (time: Double, value: Double)?
    /// Был глубокий (ниже −h) отсчёт, после которого ждём пересечение вверх; и наоборот.
    private var lowArmed = false
    private var highArmed = false
    /// Время первого пересечения нуля после последнего глубокого отсчёта.
    private var upCandidate: Double?
    private var downCandidate: Double?
    /// Огибающие лепестков, g (≥ 0): наибольшее недавнее s и −s, забываются со временем.
    private var envelopeHigh = 0.0
    private var envelopeLow = 0.0

    init(parameters: TempoParameters = .default) {
        precondition(parameters.isValid, "Неверные параметры темпа")
        self.parameters = parameters
    }

    /// Обрабатывает один отсчёт сигнала. Возвращает событие, если оно подтвердилось на
    /// этом отсчёте (сигнал ушёл за порог с другой стороны нуля); время события раньше:
    /// это само пересечение нуля.
    ///
    /// Отсчёт с NaN или бесконечностью, а также с временем не позже прошлого принятого
    /// игнорируется целиком.
    ///
    /// Разрыв во времени (пропали замеры) не обрабатывается. Сам фильтр счётчика после
    /// разрыва продолжает со старого состояния, поэтому пересечение нуля приходит уже
    /// после разрыва, с опозданием до его длины (docs/defense/tempo.md, ограничения).
    mutating func process(time t: Double, value s: Double) -> SpeedPeakEvent? {
        guard t.isFinite, s.isFinite else { return nil }
        if let previous, t <= previous.time { return nil }
        let h = parameters.speedPeakThreshold
        let r = parameters.relativeThreshold

        // 1. Забывание огибающих и поиск пересечения нуля между прошлым и этим отсчётом.
        if let (tPrev, sPrev) = previous {
            // Без забывания один сильный толчок запретил бы взвод до конца записи.
            let k = exp(-(t - tPrev) / parameters.envelopeTimeConstant)
            envelopeHigh *= k
            envelopeLow *= k
            // Запоминается только первое пересечение (кандидат уже есть: не трогаем):
            // слабое торможение после него время не сдвигает. Время уточняется линейной
            // интерполяцией; пара «прошлый, текущий» нужна ещё и потому, что при крутом
            // сигнале между −h и +h может не оказаться ни одного отсчёта.
            if sPrev <= 0, s > 0, lowArmed, upCandidate == nil {
                upCandidate = tPrev + (t - tPrev) * (0 - sPrev) / (s - sPrev)
            }
            if sPrev >= 0, s < 0, highArmed, downCandidate == nil {
                downCandidate = tPrev + (t - tPrev) * sPrev / (sPrev - s)
            }
        }

        // 2. Глубокий отсчёт: подтверждает событие с другой стороны нуля и взводит свою.
        var event: SpeedPeakEvent?
        if s < -h {
            if highArmed, let candidate = downCandidate {
                event = .returning(time: candidate)
                highArmed = false
                downCandidate = nil
            }
            if lowArmed {
                // Сигнал вернулся в глубину: пересечение вверх было шумом в паузе.
                upCandidate = nil
            } else if s < -r * envelopeHigh {
                // Относительный порог: эхо фильтра после сильного горба трекер не взводит.
                lowArmed = true
                upCandidate = nil
            }
        } else if s > h {
            if lowArmed, let candidate = upCandidate {
                event = .departure(time: candidate)
                lowArmed = false
                upCandidate = nil
            }
            if highArmed {
                downCandidate = nil
            } else if s > r * envelopeLow {
                highArmed = true
                downCandidate = nil
            }
        }

        // 3–4. Огибающие обновляются после сравнений: отсчёт не сравнивается сам с собой.
        envelopeHigh = max(envelopeHigh, s)
        envelopeLow = max(envelopeLow, -s)
        previous = (t, s)
        return event
    }

    /// Возвращает трекер в начальное состояние с теми же параметрами.
    mutating func reset() {
        self = SpeedPeakTracker(parameters: parameters)
    }
}
