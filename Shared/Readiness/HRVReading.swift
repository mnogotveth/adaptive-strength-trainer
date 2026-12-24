import Foundation

/// Показатель вариабельности. SDNN и RMSSD не подменяют друг друга (Task Force 1996),
/// поэтому у каждого своя норма.
enum HRVMetric: String, Sendable, Codable, CaseIterable {
    /// Свой RMSSD по серии ударов (`Shared/HRV/`).
    case rmssd
    /// SDNN от Apple из HealthKit: запасной вход, если часы не пишут серии ударов.
    case sdnn
}

/// Условие замера. Медленное дыхание в сеансе «Дыхание» поднимает дыхательную аритмию,
/// поэтому такие замеры и фоновые серии в одной норме не смешиваются.
enum HRVContext: String, Sendable, Codable, CaseIterable {
    case breathing
    case background
}

/// Канал вариабельности: показатель и условие. Значения разных каналов никогда не смешиваются.
struct HRVChannel: Sendable, Codable, Hashable {
    var metric: HRVMetric
    var context: HRVContext
}

/// Один замер вариабельности, переведённый на краю приложения.
struct HRVReading: Sendable, Equatable {
    /// Начало серии или образца SDNN.
    var date: Date
    var channel: HRVChannel
    /// ln(показателя в мс). Логарифм, потому что распределение RMSSD скошено вправо (Plews 2012, 2013).
    var lnValue: Double

    /// nil, если отчёт ненадёжен (`!isReliable`) или `lnRMSSD == nil`.
    static func rmssd(_ report: RMSSDReport, date: Date, context: HRVContext) -> HRVReading? {
        guard report.isReliable, let lnRMSSD = report.lnRMSSD else { return nil }
        return HRVReading(date: date, channel: HRVChannel(metric: .rmssd, context: context), lnValue: lnRMSSD)
    }

    /// lnValue = log(milliseconds). nil, если milliseconds не конечное или ≤ 0.
    static func sdnn(milliseconds: Double, date: Date, context: HRVContext) -> HRVReading? {
        guard milliseconds.isFinite, milliseconds > 0 else { return nil }
        return HRVReading(date: date, channel: HRVChannel(metric: .sdnn, context: context), lnValue: log(milliseconds))
    }
}

/// Пульс покоя за день из HealthKit (`restingHeartRate`), уд/мин. date: startDate образца.
struct RestingHeartRateReading: Sendable, Equatable {
    var date: Date
    var bpm: Double
}
