import Foundation

// Линия пульса на отдыхе. Только для показа:
// когда отдых закончен, решает RestTimer, и линия на это не влияет.

extension WatchFlow {
    struct PulsePoint: Sendable, Equatable {
        /// Секунды от начала отдыха.
        var t: Double
        var bpm: Double
        /// Перед точкой замеров долго не было: линия здесь рвётся, а не проводится наугад.
        var isAfterGap = false
    }

    /// Пульс от начала отдыха, прореженный до постоянного числа точек.
    ///
    /// Отдых разбит на `maxPoints` равных отрезков, в каждом остаётся последний замер. Не
    /// среднее: последняя точка линии обязана совпадать с числом пульса рядом с ней.
    struct RestPulseTrace: Sendable, Equatable {
        /// На 40 мм линия шириной около 150 пунктов: чаще, чем через 4 пункта, точки не видны.
        static let maxPoints = 40
        /// Тот же возраст, после которого замеру не верит таймер отдыха.
        static let maxGapS = RestTimer.Rule.maxSampleAgeS

        /// Секунды сеанса.
        let startedAt: Double
        /// Наибольшая длина отдыха: вся ширина графика.
        let lengthS: Double
        private(set) var points: [PulsePoint] = []

        init(startedAt: Double, window: RestWindow) {
            self.startedAt = startedAt
            lengthS = window.maxS
        }

        /// - Parameter t: секунды сеанса.
        mutating func add(bpm: Double, t: Double) {
            let elapsed = t - startedAt
            guard bpm.isFinite, bpm > 0, elapsed >= 0, elapsed <= lengthS, lengthS > 0 else { return }
            guard let last = points.last else {
                points.append(PulsePoint(t: elapsed, bpm: bpm))
                return
            }
            guard elapsed > last.t else { return }
            if slot(elapsed) == slot(last.t) {
                // Разрыв перед отрезком остаётся разрывом, хотя сам замер в нём сменился.
                points[points.count - 1] = PulsePoint(t: elapsed, bpm: bpm, isAfterGap: last.isAfterGap)
            } else {
                points.append(PulsePoint(t: elapsed, bpm: bpm, isAfterGap: elapsed - last.t > Self.maxGapS))
            }
        }

        private func slot(_ elapsed: Double) -> Int {
            // Замер ровно в конце отдыха относится к последнему отрезку, а не к лишнему.
            min(Int(elapsed / lengthS * Double(Self.maxPoints)), Self.maxPoints - 1)
        }

        /// Пульса сейчас нет: замеров не было вовсе или последний слишком старый. В первые
        /// секунды отдыха годится пульс, измеренный ещё в подходе.
        /// - Parameter t: секунды сеанса.
        func isLost(at t: Double, lastBpm: Double?) -> Bool {
            lastBpm == nil || t - startedAt - (points.last?.t ?? 0) > Self.maxGapS
        }

        // MARK: - Масштаб

        struct Place: Sendable, Equatable {
            /// 0 начало отдыха, 1 наибольшая длина.
            var x: Double
            /// 0 низ, 1 верх.
            var y: Double
        }

        struct Chart: Sendable, Equatable {
            /// Куски линии между разрывами, без пустых.
            var segments: [[Place]]
            /// Высота цели; nil, если таймер пульсу не верит и ждёт по времени.
            var targetY: Double?
            var last: Place? { segments.last?.last }
        }

        /// Наименьший размах шкалы, уд/мин. Без него ровный пульс давал бы деление на ноль, а
        /// дрожание на 2 удара выглядело бы как обвал. Столько же таймер считает заметным подъёмом.
        static let minSpanBpm = RestTimer.Rule.minRiseBpm

        /// - Parameter targetBpm: `RestState.recoveryBpm`.
        func chart(targetBpm: Double?) -> Chart {
            let target = targetBpm.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let values = points.map(\.bpm) + (target.map { [$0] } ?? [])
            guard let low = values.min(), let high = values.max() else { return Chart(segments: [], targetY: nil) }
            let span = max(high - low, Self.minSpanBpm)
            // Узкий размах расширяется в обе стороны: ровная линия идёт посередине.
            let bottom = (low + high - span) / 2
            func y(_ bpm: Double) -> Double { (bpm - bottom) / span }
            var segments: [[Place]] = []
            for point in points {
                let place = Place(x: point.t / lengthS, y: y(point.bpm))
                if point.isAfterGap || segments.isEmpty {
                    segments.append([place])
                } else {
                    segments[segments.count - 1].append(place)
                }
            }
            return Chart(segments: segments, targetY: target.map(y))
        }
    }
}
