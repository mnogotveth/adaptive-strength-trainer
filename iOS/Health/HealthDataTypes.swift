// Свои типы данных «Здоровья»: источник образца, числовое значение, серия ударов,
// удар, стадия и интервал сна, ошибка чтения.
// HealthKit сюда не импортируется: объекты HealthKit переводятся в эти структуры
// на краю (HealthDataReader.swift), дальше экран и отчёт работают только с ними.
// Поэтому файл собирается в строгом Swift 6 на голом macOS и потом без правок
// переедет в Shared/.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation

/// Кто записал образец и на каком устройстве.
/// Главное поле для проверки: productType. По нему видно, пришёл образец
/// с часов (у SE 1-го поколения Watch5,9...Watch5,12), с iPhone или откуда-то ещё.
struct HealthSource: Sendable, Hashable {
    enum Kind: Sendable, Equatable { case watch, phone, other, unknown }

    let name: String              // HKSource.name
    let bundleIdentifier: String  // HKSource.bundleIdentifier
    let productType: String?      // HKSourceRevision.productType, например "Watch5,9"
    let systemVersion: String     // "10.6.2"
    let deviceName: String?       // HKDevice.name
    let deviceModel: String?      // HKDevice.model
    let deviceHardware: String?   // HKDevice.hardwareVersion

    /// Кому верить, если источников несколько (`ReadinessInput.preferred`).
    var origin: SampleOrigin { SampleOrigin(bundleIdentifier: bundleIdentifier, productType: knownProductType) }

    /// Вид устройства по префиксу productType. Пустую строку считаем тем же,
    /// что nil: в ней нет сведений об устройстве.
    var kind: Kind {
        guard let productType = knownProductType else { return .unknown }
        if productType.hasPrefix("Watch") { return .watch }
        if productType.hasPrefix("iPhone") { return .phone }
        return .other
    }

    var kindLabel: String {
        switch kind {
        case .watch: return "часы"
        case .phone: return "iPhone"
        case .other: return "другое устройство"
        case .unknown: return "устройство неизвестно"
        }
    }

    /// Короткая подпись для строк списка: "Apple Watch [Watch5,9]".
    var shortLabel: String {
        "\(name) [\(productTypeText)]"
    }

    /// Всё, что известно об источнике, одной строкой для отчёта.
    var fullDescription: String {
        "\(name) [\(kindLabel), \(productTypeText), ОС \(systemVersion)]; "
            + "bundle \(bundleIdentifier); "
            + "устройство: \(deviceName ?? "нет"), \(deviceModel ?? "нет"), \(deviceHardware ?? "нет")"
    }

    private var knownProductType: String? {
        guard let productType, !productType.isEmpty else { return nil }
        return productType
    }

    private var productTypeText: String {
        knownProductType ?? "тип неизвестен"
    }
}

/// Одно числовое значение: SDNN в мс или пульс покоя в уд/мин.
struct HealthQuantityReading: Sendable, Equatable {
    let start: Date
    let end: Date
    let value: Double
    let source: HealthSource
}

/// Серия межударных интервалов без самих ударов. Удары читаются отдельно
/// по id, чтобы список серий загружался быстро.
struct HeartbeatSeriesInfo: Sendable, Equatable, Identifiable {
    let id: UUID                  // UUID образца HealthKit
    let start: Date
    let end: Date
    let reportedBeatCount: Int    // HKSeriesSample.count
    let source: HealthSource
}

// Один удар серии описывает общий тип `Heartbeat` из Shared/HRV/Heartbeat.swift:
// тот же тип принимает расчёт RMSSD, поэтому экран и расчёт видят одни данные.

/// Стадия сна из HKCategoryValueSleepAnalysis. Нераспознанное значение
/// сохраняется с сырым числом, чтобы в отчёте было видно, что пришло.
enum SleepStage: Sendable, Hashable {
    case inBed, asleepUnspecified, asleepCore, asleepDeep, asleepREM, awake
    case unknown(Int)

    /// Английское имя в скобках убирает двусмысленность перевода в отчёте.
    var label: String {
        switch self {
        case .inBed: return "в кровати (inBed)"
        case .asleepUnspecified: return "сон без стадии (asleepUnspecified)"
        case .asleepCore: return "базовый сон (asleepCore)"
        case .asleepDeep: return "глубокий сон (asleepDeep)"
        case .asleepREM: return "быстрый сон (asleepREM)"
        case .awake: return "бодрствование (awake)"
        case .unknown(let raw): return "неизвестная категория \(raw)"
        }
    }

    /// Порядок показа: inBed, asleepUnspecified, asleepCore, asleepDeep,
    /// asleepREM, awake, затем неизвестные по возрастанию сырого значения.
    /// Фиксированный порядок нужен, чтобы отчёты разных дней сравнивались глазами.
    static func displayOrder(_ a: SleepStage, _ b: SleepStage) -> Bool {
        let ka = a.orderKey
        let kb = b.orderKey
        return ka.rank != kb.rank ? ka.rank < kb.rank : ka.raw < kb.raw
    }

    private var orderKey: (rank: Int, raw: Int) {
        switch self {
        case .inBed: return (0, 0)
        case .asleepUnspecified: return (1, 0)
        case .asleepCore: return (2, 0)
        case .asleepDeep: return (3, 0)
        case .asleepREM: return (4, 0)
        case .awake: return (5, 0)
        case .unknown(let raw): return (6, raw)
        }
    }
}

extension SleepStage {
    /// Считается ли стадия сном для индекса готовности. «В кровати» и
    /// «бодрствование» сном не считаются, неизвестная категория тоже: лучше
    /// недосчитать сон, чем приписать его по догадке.
    /// Без default: новая стадия не пройдёт мимо этого решения молча.
    var countsAsAsleep: Bool {
        switch self {
        case .asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM: return true
        case .inBed, .awake, .unknown: return false
        }
    }
}

/// Один интервал сна от одного источника.
struct SleepSegment: Sendable, Equatable {
    let start: Date
    let end: Date
    let stage: SleepStage
    let source: HealthSource
}

/// Ошибка чтения одного раздела, уже переведённая в текст.
/// Текст, а не исходная ошибка: так результат Sendable и Equatable,
/// а экран и отчёт показывают одно и то же.
struct HealthReadFailure: Error, Sendable, Equatable {
    let message: String
}

extension HealthReadFailure {
    /// Перевод любой ошибки в текст. Наша ошибка остаётся как есть; у чужой
    /// добавляются домен и код NSError: по ним ошибку HealthKit можно найти
    /// в документации, даже если её описание на непонятном языке.
    init(_ error: any Error) {
        if let failure = error as? HealthReadFailure {
            self = failure
            return
        }
        let nsError = error as NSError
        self.init(message: "\(nsError.localizedDescription) (\(nsError.domain), код \(nsError.code))")
    }
}
