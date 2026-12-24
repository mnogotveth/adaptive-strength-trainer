import Foundation

/// Объединение интервалов времени. Общая операция, не тип сна.
///
/// Зачем: сон за ночь пишут несколько источников (часы, iPhone, другие приложения), их интервалы
/// пересекаются. Сумма длительностей посчитала бы одно и то же время дважды, поэтому длительность
/// ночи считается по объединению.
enum IntervalUnion {
    /// Слитые интервалы по возрастанию начала, без пересечений и касаний.
    /// Интервалы нулевой длины отбрасываются: они ничего не добавляют к времени. Пустой ввод: пустой массив.
    static func merge(_ intervals: [DateInterval]) -> [DateInterval] {
        // `duration > 0` заодно отсекает NaN: сравнение с NaN всегда ложно.
        let sorted = intervals.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        guard var currentStart = sorted.first?.start, var currentEnd = sorted.first?.end else { return [] }

        var result: [DateInterval] = []
        for interval in sorted.dropFirst() {
            // Касание (начало следующего равно концу текущего) тоже сливается:
            // между интервалами нет промежутка, это один непрерывный сон.
            if interval.start <= currentEnd {
                currentEnd = max(currentEnd, interval.end)
            } else {
                result.append(DateInterval(start: currentStart, end: currentEnd))
                currentStart = interval.start
                currentEnd = interval.end
            }
        }
        result.append(DateInterval(start: currentStart, end: currentEnd))
        return result
    }

    /// Длительность объединения, с. Пустой ввод: 0.
    static func totalDuration(_ intervals: [DateInterval]) -> TimeInterval {
        merge(intervals).reduce(0) { $0 + $1.duration }
    }
}
