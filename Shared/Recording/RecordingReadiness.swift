import Foundation

// Готовность на утро тренировки в events.csv (событие readiness).
//
// Без него исследованию связи готовности с результатом не на что опереться: в set_plan
// виден только сниженный вес, а readiness.json на iPhone хранит лишь последний итог.

extension Recording {
    /// Событие readiness, один раз за сеанс.
    /// detail: `zone=yellow;multiplier=0.75;hrv_sd=-0.62;rhr_sd=0.4;sleep_h=6.5`.
    /// Нет значения, нет ключа. zone=none: норма ещё не набралась.
    struct ReadinessStamp: Equatable, Sendable {
        var zone: ReadinessZone?
        var multiplier: Double
        /// Отклонение вариабельности от личной нормы, в SD.
        var hrvDeviationSD: Double?
        var restingHeartRateDeviationSD: Double?
        var sleepHours: Double?

        init(zone: ReadinessZone?, multiplier: Double, hrvDeviationSD: Double? = nil,
             restingHeartRateDeviationSD: Double? = nil, sleepHours: Double? = nil) {
            self.zone = zone
            self.multiplier = multiplier
            self.hrvDeviationSD = hrvDeviationSD
            self.restingHeartRateDeviationSD = restingHeartRateDeviationSD
            self.sleepHours = sleepHours
        }

        /// nil: нет zone или multiplier, незнакомая зона, число не конечное, множитель вне (0, 1].
        /// Незнакомые ключи пропускаются, чтобы новая версия часов могла дописать своё.
        init?(detail: String) {
            guard let values = Recording.eventValues(detail), let code = values["zone"],
                  let multiplier = values["multiplier"].flatMap({ Double($0) }),
                  multiplier.isFinite, multiplier > 0, multiplier <= 1 else { return nil }
            let zone = ReadinessZone.allCases.first { $0.code == code }
            guard zone != nil || code == "none" else { return nil }
            var numbers: [String: Double] = [:]
            for key in ["hrv_sd", "rhr_sd", "sleep_h"] {
                guard let text = values[key] else { continue }
                // Испорченное число это испорченная строка, а не «значения нет».
                guard let number = Double(text), number.isFinite else { return nil }
                numbers[key] = number
            }
            self.init(zone: zone, multiplier: multiplier, hrvDeviationSD: numbers["hrv_sd"],
                      restingHeartRateDeviationSD: numbers["rhr_sd"], sleepHours: numbers["sleep_h"])
        }

        var detail: String {
            var parts = ["zone=\(zone?.code ?? "none")",
                         "multiplier=\(Recording.formatFixed(multiplier, decimals: 2))"]
            for (key, value) in [("hrv_sd", hrvDeviationSD), ("rhr_sd", restingHeartRateDeviationSD),
                                 ("sleep_h", sleepHours)] {
                let text = Recording.formatFixed(value, decimals: 2)
                if !text.isEmpty { parts.append("\(key)=\(text)") }
            }
            return parts.joined(separator: ";")
        }
    }

    /// Первая разобранная строка readiness; nil, если её нет.
    static func readinessStamp(in events: [EventRow]) -> ReadinessStamp? {
        for row in events where row.event == EventKind.readiness.rawValue {
            if let stamp = ReadinessStamp(detail: row.detail) { return stamp }
        }
        return nil
    }
}
