// Разбор ударов одной серии межударных интервалов: где пропуски, какие
// интервалы между соседними ударами, их минимум, медиана и максимум.
// Это проверка сырых данных: никакой очистки артефактов и никакого RMSSD
// (они будут отдельным шагом в Shared/). Только Foundation, строгий Swift 6;
// потом переедет в Shared/ вместе с проверками в SelfTest/.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation

/// Что даёт удар относительно предыдущего.
enum BeatStep: Sendable, Equatable {
    /// Первый удар серии: предыдущего нет, интервала нет.
    case first
    /// Перед ударом пропуск: интервал через пропуск не RR, в статистику не идёт.
    case gap
    /// Нормальный интервал от предыдущего удара, мс, больше 0.
    case interval(Double)
    /// Время не выросло (разность ≤ 0 мс): аномалия, в статистику не идёт.
    case nonIncreasing(Double)
}

/// Сводка по ударам серии.
struct BeatIntervalSummary: Sendable, Equatable {
    let beatCount: Int
    /// Сколько ударов с флагом precededByGap, включая первый удар.
    let gapCount: Int
    let firstBeatTime: TimeInterval?
    let lastBeatTime: TimeInterval?
    let intervalCount: Int
    let nonIncreasingCount: Int
    let minIntervalMs: Double?
    let medianIntervalMs: Double?
    let maxIntervalMs: Double?

    /// Удары берутся в порядке HealthKit и не сортируются: если время
    /// где-то не растёт, это само по себе находка проверки.
    init(beats: [Heartbeat]) {
        // Одна реализация разбора: сводка считается по тем же шагам,
        // что показывает экран серии.
        var intervals: [Double] = []
        var nonIncreasing = 0
        for step in Self.steps(beats) {
            switch step {
            case .first, .gap: break
            case .interval(let ms): intervals.append(ms)
            case .nonIncreasing: nonIncreasing += 1
            }
        }
        let sorted = intervals.sorted()

        beatCount = beats.count
        gapCount = beats.reduce(0) { $0 + ($1.precededByGap ? 1 : 0) }
        firstBeatTime = beats.first?.timeSinceSeriesStart
        lastBeatTime = beats.last?.timeSinceSeriesStart
        intervalCount = intervals.count
        nonIncreasingCount = nonIncreasing
        minIntervalMs = sorted.first
        maxIntervalMs = sorted.last
        medianIntervalMs = Self.median(ofSorted: sorted)
    }

    /// Шаг для каждого удара, steps(b).count == b.count.
    static func steps(_ beats: [Heartbeat]) -> [BeatStep] {
        var result: [BeatStep] = []
        result.reserveCapacity(beats.count)
        for i in beats.indices {
            if i == beats.startIndex {
                // Флаг пропуска у первого удара на шаг не влияет: интервала нет всё равно.
                result.append(.first)
            } else if beats[i].precededByGap {
                result.append(.gap)
            } else {
                let deltaMs = (beats[i].timeSinceSeriesStart - beats[i - 1].timeSinceSeriesStart) * 1000
                // NaN не больше нуля, поэтому попадёт в «время не растёт»
                // и не испортит минимум, медиану и максимум.
                result.append(deltaMs > 0 ? .interval(deltaMs) : .nonIncreasing(deltaMs))
            }
        }
        return result
    }

    /// Медиана уже отсортированного массива: средний элемент при нечётном числе,
    /// среднее двух средних при чётном. Медиана, а не среднее: один артефакт
    /// (например, пропущенный удар, интервал вдвое длиннее) её почти не сдвигает.
    private static func median(ofSorted values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let mid = values.count / 2
        if values.count % 2 == 1 {
            return values[mid]
        }
        return (values[mid - 1] + values[mid]) / 2
    }
}
