import Foundation

// Рабочий вес по дням для «Прогресса».
//
// Один день это одна точка: самый тяжёлый подход, где сделаны все заданные повторения.
// Подход, не доведённый до задания, силу не показывает: 100 кг на 2 раза вместо 8 это
// не новый рабочий вес. Облегчённый день в линию не входит: вес снизила готовность,
// а не сила, и линия показала бы спад, которого не было.

struct ExerciseProgress: Sendable, Equatable {
    /// Код упражнения из sets.csv.
    let code: String
    /// Дни по возрастанию, номера не повторяются.
    let days: [Day]

    struct Day: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            /// Обычный день: входит в линию, прирост и лучший подход.
            case regular
            /// Готовность снизила вес. На графике отдельной точкой.
            case light
            /// Заданных повторений нет ни в одном подходе. На графике нет, в списке есть:
            /// иначе тренировка пропала бы с экрана без объяснения.
            case missed
        }

        /// Номер дня календаря (`dayNumber`).
        let number: Int
        let kind: Kind
        let weightKg: Double
        let reps: Int
        let reserve: Recording.RepsInReserve?
    }

    /// Что растёт по вертикали.
    enum Measure: Sendable { case weight, reps }

    /// Столько обычных дней нужно для линии: две точки это ещё не ход, а разница.
    static let chartMinimum = 3

    var regular: [Day] { days.filter { $0.kind == .regular } }
    /// Дни на графике: обычные и облегчённые.
    var plotted: [Day] { days.filter { $0.kind != .missed } }
    var hasChart: Bool { regular.count >= Self.chartMinimum }

    /// Свой вес без груза: вес всегда 0 и ничего не показывает, растут повторения.
    var measure: Measure { days.allSatisfy { $0.weightKg == 0 } ? .reps : .weight }

    func value(_ day: Day) -> Double {
        switch measure {
        case .weight: day.weightKg
        case .reps: Double(day.reps)
        }
    }

    /// Последний обычный день минус первый. nil, если обычный день один или их нет:
    /// сравнивать не с чем, а 0 читался бы как «не вырос».
    var gain: Double? {
        let regular = regular
        guard regular.count >= 2, let first = regular.first, let last = regular.last else { return nil }
        return value(last) - value(first)
    }

    /// Самый тяжёлый обычный день, при равном весе с большим числом повторений, из равных первый.
    var best: Day? {
        regular.reduce(nil) { best, day in
            guard let best else { return day }
            return (day.weightKg, day.reps) > (best.weightKg, best.reps) ? day : best
        }
    }

    /// Наибольший расчётный максимум обычных дней. nil, если его нельзя посчитать ни для одного.
    ///
    /// - Parameter equipment: nil, если упражнения нет в справочнике.
    func estimatedMax(equipment: Equipment?) -> Double? {
        // У своего веса доля тела в подъёме неизвестна. Незнакомое упражнение может быть
        // таким же, а у гантелей и тренажёра это максимум в тех же единицах, что и запись.
        guard let equipment, equipment != .bodyweight else { return nil }
        return regular.compactMap {
            OneRepMax.estimate(weightKg: $0.weightKg, reps: $0.reps, reserve: $0.reserve)
        }.max()
    }

    // MARK: - График

    /// Границы оси Y: значения с запасом 10 %. С нуля не начинаем: прибавка 2,5 кг
    /// на фоне 100 кг стала бы незаметной. nil: показывать нечего.
    var scale: ClosedRange<Double>? {
        let values = plotted.map(value)
        guard let low = values.min(), let high = values.max() else { return nil }
        // Все значения равны: ось нулевой высоты не нарисовать.
        let margin = high > low ? (high - low) * 0.1 : 1
        return (low - margin)...(high + margin)
    }

    /// Ближайшая к пальцу точка графика. Дни между тренировками пустые, выбрать можно
    /// только тренировку. При равном расстоянии берётся поздняя.
    func plottedDay(nearest x: Double) -> Day? {
        guard x.isFinite else { return nil }
        return plotted.min { a, b in
            let (left, right) = (abs(Double(a.number) - x), abs(Double(b.number) - x))
            return left == right ? a.number > b.number : left < right
        }
    }

    // MARK: - Сборка

    /// Прогресс каждого упражнения, в котором есть хоть один годный подход.
    ///
    /// Порядок: базовые, как в программе, затем остальные по первому появлению. По числу
    /// тренировок было бы «полезнее», но переключатель менял бы порядок сам собой.
    static func all(from records: [Recording.SessionOverview], fallbackTimeZone: TimeZone = .current) -> [ExerciseProgress] {
        var candidates: [String: [Int: [Candidate]]] = [:]
        var order: [String] = Exercise.allCases.map(\.rawValue)
        let dated = records.compactMap { record in record.startDate.map { (record, $0) } }.sorted { $0.1 < $1.1 }
        for (record, start) in dated {
            // День по поясу часов из записи: после переезда прошлые тренировки не должны
            // переползти на соседний день.
            let zone = record.timeZoneIdentifier.flatMap { TimeZone(identifier: $0) } ?? fallbackTimeZone
            let number = dayNumber(start, in: zone)
            for row in record.sets ?? [] {
                guard let candidate = Candidate(row, plan: record.plans[row.setNumber]) else { continue }
                candidates[row.exercise, default: [:]][number, default: []].append(candidate)
                if !order.contains(row.exercise) { order.append(row.exercise) }
            }
        }
        return order.compactMap { code in
            guard let days = candidates[code] else { return nil }
            return ExerciseProgress(code: code, days: days.sorted { $0.key < $1.key }.compactMap { day($0.key, $0.value) })
        }
    }

    /// Подход, который может стать точкой дня.
    private struct Candidate {
        let weightKg: Double
        let reps: Int
        let reserve: Recording.RepsInReserve?
        let kind: Day.Kind

        /// nil: разминка или нет веса либо повторений.
        init?(_ row: Recording.SetRow, plan: Recording.SetPlan?) {
            guard plan?.kind != .warmup, let weight = row.weightKg, weight.isFinite, weight >= 0,
                  let reps = row.repsActual, reps >= 1 else { return nil }
            weightKg = weight
            self.reps = reps
            reserve = row.rir
            // Без плана (свободная тренировка, старая запись) задания нет, годится любой подход.
            if let target = plan?.targetReps, reps < target {
                kind = .missed
            } else {
                kind = plan?.isLight == true ? .light : .regular
            }
        }

        /// Вес, потом повторения. При полном равенстве важнее подход ближе к отказу: запас
        /// у него определён точнее (docs/research/one-rep-max.md), неотмеченный последний.
        func isBetter(than other: Candidate) -> Bool {
            if weightKg != other.weightKg { return weightKg > other.weightKg }
            if reps != other.reps { return reps > other.reps }
            return (reserve?.minReps ?? Int.max) < (other.reserve?.minReps ?? Int.max)
        }
    }

    /// Две тренировки за день дают одну точку. Обычная важнее облегчённой, а недоделанная
    /// берётся, только если других нет.
    private static func day(_ number: Int, _ candidates: [Candidate]) -> Day? {
        for kind in [Day.Kind.regular, .light, .missed] {
            var top: Candidate?
            for candidate in candidates where candidate.kind == kind {
                if top.map(candidate.isBetter) ?? true { top = candidate }
            }
            if let top {
                return Day(number: number, kind: kind, weightKg: top.weightKg, reps: top.reps, reserve: top.reserve)
            }
        }
        return nil
    }

    // MARK: - Дни

    /// Номер календарного дня: сколько дней прошло с 1 января 1970 года. Число, а не дата:
    /// расстояния на оси тогда не зависят от перевода часов и пояса.
    static func dayNumber(_ date: Date, in zone: TimeZone) -> Int {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        let parts = local.dateComponents([.year, .month, .day], from: date)
        return Int(((utc.date(from: parts) ?? date).timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// Полдень этого дня в нужном поясе, чтобы написать дату словами. Не полночь: в день
    /// перевода часов её может не быть.
    static func date(ofDay number: Int, in zone: TimeZone) -> Date {
        let start = Date(timeIntervalSince1970: Double(number) * 86_400)
        var parts = utc.dateComponents([.year, .month, .day], from: start)
        parts.hour = 12
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        return local.date(from: parts) ?? start
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
}
