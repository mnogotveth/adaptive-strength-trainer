import Foundation

/// Привязка моментов к дням через календарь.
///
/// Всё считается календарём, никогда делением секунд на 86 400: в день перевода часов
/// в сутках 23 или 25 часов, и наивное деление относит момент не к тому дню.
/// Часовой пояс приходит внутри `Calendar` параметром, поэтому проверки детерминированы.
enum ReadinessDays {
    /// Утро: час по календарю меньше этого (с 00:00 до 11:59:59).
    /// В исследованиях вариабельность мерили сразу после пробуждения; дневные и вечерние
    /// серии снимаются после еды, кофе и тренировки, их в норму не берём.
    static let morningEndHour = 12
    /// Сдвиг для ночи, как `SleepNightSummary.dayShift` на ветке приложений: интервал сна
    /// относится к ночи на день D, если начался в [D−1 12:00; D 12:00). Одна формула
    /// с экраном проверки данных, чтобы оба относили интервалы к одной ночи.
    static let nightShift: TimeInterval = 12 * 3600

    /// Номер календарного дня момента относительно дня `day`: 0 тот же день, −1 вчера, +1 завтра.
    static func dayOffset(of date: Date, from day: Date, calendar: Calendar) -> Int {
        let from = calendar.startOfDay(for: day)
        let to = calendar.startOfDay(for: date)
        guard let days = calendar.dateComponents([.day], from: from, to: to).day else {
            preconditionFailure("Календарь не вернул число дней для запроса [.day]")
        }
        return days
    }

    static func isMorning(_ date: Date, calendar: Calendar) -> Bool {
        calendar.component(.hour, from: date) < morningEndHour
    }

    /// Номер ночи, к которой относится интервал сна с таким началом (0 ночь на день D).
    static func nightOffset(ofSleepStart start: Date, from day: Date, calendar: Calendar) -> Int {
        dayOffset(of: start.addingTimeInterval(nightShift), from: day, calendar: calendar)
    }

    /// Весь сон, отнесённый к ночи, вместе с дневным. Расчёт берёт `nightSleepSeconds`.
    /// Длительность сна ночи с номером `night` (0 ночь на день D, −1 ночь на D−1), с.
    /// nil, если у ночи нет интервалов с длительностью > 0: «нет данных» не то же, что «спал 0 ч».
    static func asleepSeconds(night: Int, intervals: [DateInterval], day: Date, calendar: Calendar) -> TimeInterval? {
        let nightIntervals = intervals.filter {
            $0.duration > 0 && nightOffset(ofSleepStart: $0.start, from: day, calendar: calendar) == night
        }
        guard !nightIntervals.isEmpty else { return nil }
        return IntervalUnion.totalDuration(nightIntervals)
    }

    /// Перерыв, который ещё не делит ночь на две: проснулся, не спал и уснул снова.
    /// Число выбрано нами, источника нет.
    static let nightBreak: TimeInterval = 3 * 3600
    /// Меньше этого запись ночи считается неполной: часы сняли или они сели. Выбрано нами.
    /// Настоящая ночь короче 3 ч тоже попадёт в «нет данных», но её человек и так помнит, а вот
    /// снятые часы каждый раз выглядели бы недосыпом и зря облегчали бы тренировку.
    static let minNightSeconds: TimeInterval = 3 * 3600

    /// Ночной сон среди интервалов одной ночи, с; nil, если целой ночи нет.
    ///
    /// Сон делится на блоки перерывами длиннее `nightBreak`. Ночь это самый длинный блок,
    /// остальные считаются дневным сном и не складываются: два часа днём недосып не отменяют.
    static func mainSleepSeconds(_ intervals: [DateInterval]) -> TimeInterval? {
        var longest = 0.0
        var current = 0.0
        var previousEnd: Date?
        for interval in IntervalUnion.merge(intervals) {
            if let previousEnd, interval.start.timeIntervalSince(previousEnd) > nightBreak { current = 0 }
            current += interval.duration
            longest = max(longest, current)
            previousEnd = interval.end
        }
        return longest >= minNightSeconds ? longest : nil
    }

    /// Ночной сон ночи `night` (номера как у `nightOffset`), с. Дневной сон не входит.
    static func nightSleepSeconds(night: Int, intervals: [DateInterval], day: Date, calendar: Calendar) -> TimeInterval? {
        mainSleepSeconds(intervals.filter {
            nightOffset(ofSleepStart: $0.start, from: day, calendar: calendar) == night
        })
    }

    /// Среднее значений по дням: ключ номер дня относительно `day`. Нечисловые значения пропускаются.
    /// morningOnly: брать только утренние моменты.
    ///
    /// Несколько замеров за день дают одно дневное значение: дальше окна считают дни, а не замеры
    /// (три замера за одно утро не заменяют три утра).
    static func dailyMeans(_ values: [(date: Date, value: Double)], from day: Date,
                           calendar: Calendar, morningOnly: Bool) -> [Int: Double] {
        var sums: [Int: (sum: Double, count: Int)] = [:]
        for item in values where item.value.isFinite {
            if morningOnly && !isMorning(item.date, calendar: calendar) { continue }
            let key = dayOffset(of: item.date, from: day, calendar: calendar)
            let old = sums[key] ?? (0, 0)
            sums[key] = (old.sum + item.value, old.count + 1)
        }
        return sums.mapValues { $0.sum / Double($0.count) }
    }
}
