import Foundation

// Таймер отдыха.
// Решает время, пульс только уточняет внутри диапазона: в силовой работе пульс с запястья
// неточен и запаздывает (docs/research/literature-rep-counting.md, п. 10).
// Источники чисел: docs/research/rest-timer.md.

extension WatchFlow {
    /// Отдых не короче minS и не длиннее maxS, секунды.
    struct RestWindow: Sendable, Equatable {
        var minS: Double
        var maxS: Double

        /// Тяжёлый подход (до 6 повторений до отказа): 3-5 минут, ACSM 2009 для 1-6ПМ.
        static let heavy = RestWindow(minS: 180, maxS: 300)
        /// Остальные: 1-2 минуты, ACSM 2009 для 6-12ПМ.
        static let normal = RestWindow(minS: 60, maxS: 120)
    }

    struct RestState: Sendable, Equatable {
        enum End: String, Sendable { case pulse, time }

        /// Нажатие «Конец подхода», секунды сеанса.
        var startedAt: Double
        var window: RestWindow
        /// До какого пульса ждём. nil: пульсу не верим, отдых по времени.
        var recoveryBpm: Double?
        /// Чем закончился отдых; nil, пока он идёт.
        var end: End?
    }

    /// Всё время в секундах сеанса. Часов внутри нет: время передаёт владелец, поэтому
    /// таймер проверяется самотестом без ожидания.
    struct RestTimer: Sendable {
        /// Пороги это выбор, источника с готовым числом нет (docs/research/rest-timer.md).
        enum Rule {
            /// Какая доля подъёма пульса должна остаться: ждём, пока он упадёт наполовину.
            static let recoveryShare = 0.5
            /// Подъём меньше этого слишком мал, чтобы судить по нему о восстановлении, уд/мин.
            static let minRiseBpm = 20.0
            /// Замер старше ничего не говорит о «сейчас», с.
            static let maxSampleAgeS = 15.0
        }

        private var current: RestState?
        /// Наименьший пульс сеанса по всем принятым замерам.
        private var lowest: Double?
        private var setStartedAt: Double?
        /// Наименьший до начала последнего подхода.
        private var baseline: Double?
        /// Наибольший от начала последнего подхода: после подхода пульс ещё растёт.
        private var peak: Double?
        private var last: (t: Double, bpm: Double)?
        private var beforeLast: Double?

        var state: RestState? {
            guard var state = current else { return nil }
            state.recoveryBpm = recoveryBpm
            return state
        }

        private var recoveryBpm: Double? {
            guard let baseline, let peak, peak - baseline >= Rule.minRiseBpm else { return nil }
            return baseline + Rule.recoveryShare * (peak - baseline)
        }

        mutating func addHeartRate(bpm: Double, t: Double) {
            guard bpm.isFinite, bpm > 0, t.isFinite else { return }
            // Замер из прошлого порядок «двух последних» только испортил бы.
            if let last, t <= last.t { return }
            lowest = min(lowest ?? bpm, bpm)
            if let setStartedAt {
                // Замер, снятый до начала подхода, может прийти уже после нажатия.
                if t < setStartedAt {
                    baseline = min(baseline ?? bpm, bpm)
                } else {
                    peak = max(peak ?? bpm, bpm)
                }
            }
            beforeLast = last?.bpm
            last = (t, bpm)
        }

        mutating func setStarted(t: Double) {
            guard t.isFinite else { return }
            current = nil
            setStartedAt = t
            baseline = lowest
            peak = nil
        }

        /// - Parameter window: nil, если отдыхать не к чему (последний подход плана).
        mutating func setEnded(t: Double, window: RestWindow?) {
            current = nil
            guard let window, t.isFinite else { return }
            current = RestState(startedAt: t, window: window)
        }

        mutating func cancel() {
            current = nil
        }

        /// true ровно один раз: отдых только что закончился.
        mutating func tick(t: Double) -> Bool {
            guard t.isFinite, let state = current, state.end == nil else { return false }
            let elapsed = t - state.startedAt
            if elapsed >= state.window.minS, isRecovered(at: t) {
                current?.end = .pulse
            } else if elapsed >= state.window.maxS {
                // Запасной вариант: пульса нет, он не упал или ему нельзя верить.
                current?.end = .time
            }
            return current?.end != nil
        }

        /// Два замера подряд, а не один: защита от одиночного сбоя датчика.
        private func isRecovered(at t: Double) -> Bool {
            guard let threshold = recoveryBpm, let last, let beforeLast else { return false }
            return last.bpm <= threshold && beforeLast <= threshold && t - last.t <= Rule.maxSampleAgeS
        }
    }
}
