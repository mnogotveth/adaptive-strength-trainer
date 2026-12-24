// Чтение данных из HealthKit: разрешение и запросы за период.
// Единственный файл, который импортирует HealthKit. Каждый объект HealthKit
// сразу переводится в свои структуры (HealthDataTypes.swift), наружу объекты
// HealthKit не выходят. Читателем пользуются два экрана: «Здоровье»
// (HealthCheckModel) и «Готовность» (ReadinessModel).
// Запросы через async/await-дескрипторы (HKSampleQueryDescriptor,
// HKHeartbeatSeriesQueryDescriptor, есть с iOS 15.4, у нас минимум iOS 17).
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import HealthKit

/// До какого изменения «Здоровье» уже просмотрено. Обёртка, чтобы объекты HealthKit не выходили наружу.
struct HealthAnchor: Sendable {
    fileprivate let value: HKQueryAnchor
}

/// Ответ слежения: новое место и были ли изменения после прежнего.
struct HealthUpdate: Sendable {
    let anchor: HealthAnchor
    let hasChanges: Bool
}

struct HealthDataReader: Sendable {
    /// Одного хранилища HealthKit на приложение достаточно (статья Apple
    /// «Setting up HealthKit»). HKHealthStore помечен Sendable.
    static let shared = HealthDataReader(store: HKHealthStore())

    /// На устройствах без HealthKit любой вызов падает с errorHealthDataUnavailable,
    /// поэтому экран проверяет это до запросов.
    static var isHealthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    /// Что читаем. Серии ударов и SDNN вместе, как советует WWDC19 (сессия 218):
    /// SDNN хранится рядом с серией и служит запасным вариантом, если серий нет.
    static let readTypes: Set<HKObjectType> = [
        HKSeriesType.heartbeat(),
        HKQuantityType(.heartRateVariabilitySDNN),
        HKQuantityType(.restingHeartRate),
        HKCategoryType(.sleepAnalysis),
    ]

    private let store: HKHealthStore

    init(store: HKHealthStore) {
        self.store = store
    }

    /// Только чтение: toShare пустой, поэтому ключ NSHealthUpdateUsageDescription
    /// в Info.plist не нужен. Если пользователь уже решил по всем типам, окно
    /// не появляется. Успех не значит, что чтение разрешено: о запрете HealthKit
    /// приложению не сообщает.
    func requestReadAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    /// SDNN в мс. Порядок не гарантирован.
    func heartRateVariabilitySDNN(from start: Date, to end: Date) async throws -> [HealthQuantityReading] {
        // Ловушка: HKUnit.second() дал бы 0,045 вместо 45.
        try await quantityReadings(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), from: start, to: end)
    }

    /// Пульс покоя в уд/мин. Порядок не гарантирован.
    func restingHeartRate(from start: Date, to end: Date) async throws -> [HealthQuantityReading] {
        try await quantityReadings(.restingHeartRate, unit: .count().unitDivided(by: .minute()), from: start, to: end)
    }

    /// Серии межударных интервалов без ударов. Порядок не гарантирован.
    func heartbeatSeries(from start: Date, to end: Date) async throws -> [HeartbeatSeriesInfo] {
        let query = HKSampleQueryDescriptor(
            predicates: [.heartbeatSeries(Self.periodPredicate(from: start, to: end))],
            sortDescriptors: [],
            limit: nil)
        let samples = try await query.result(for: store)
        return samples.map { sample in
            HeartbeatSeriesInfo(
                id: sample.uuid,
                start: sample.startDate,
                end: sample.endDate,
                reportedBeatCount: sample.count,
                source: Self.source(of: sample))
        }
    }

    /// Удары в порядке HealthKit. Нет серии с таким UUID: HealthReadFailure.
    /// Задачу отменили во время чтения: CancellationError, а не неполный список.
    /// Серия ищется заново по UUID: это лишний запрос, зато модель и экраны
    /// не держат объекты HealthKit.
    func heartbeats(inSeriesWith id: UUID) async throws -> [Heartbeat] {
        let lookup = HKSampleQueryDescriptor(
            predicates: [.heartbeatSeries(HKQuery.predicateForObject(with: id))],
            sortDescriptors: [],
            limit: 1)
        guard let sample = try await lookup.result(for: store).first else {
            throw HealthReadFailure(message: "Серия ударов не найдена в «Здоровье»")
        }
        var beats: [Heartbeat] = []
        beats.reserveCapacity(sample.count)
        for try await beat in HKHeartbeatSeriesQueryDescriptor(sample).results(for: store) {
            beats.append(Heartbeat(timeSinceSeriesStart: beat.timeIntervalSinceStart,
                                   precededByGap: beat.precededByGap))
        }
        // Последовательность ударов HealthKit построена на AsyncThrowingStream,
        // а он при отмене задачи может просто закончиться (next() вернёт nil)
        // без ошибки. Тогда цикл выше выйдет с частью ударов, и экран проверки
        // показал бы ложное расхождение с HealthKit. Проверка после цикла
        // превращает такой обрыв в ошибку отмены.
        try Task.checkCancellation()
        return beats
    }

    /// Интервалы сна. Порядок не гарантирован.
    func sleepSegments(from start: Date, to end: Date) async throws -> [SleepSegment] {
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis),
                                         predicate: Self.periodPredicate(from: start, to: end))],
            sortDescriptors: [],
            limit: nil)
        let samples = try await query.result(for: store)
        return samples.map { sample in
            SleepSegment(
                start: sample.startDate,
                end: sample.endDate,
                stage: Self.sleepStage(rawValue: sample.value),
                source: Self.source(of: sample))
        }
    }

    /// Сигнал «в «Здоровье» появились или пропали образцы наших типов», пока приложение открыто.
    ///
    /// Запрос с якорем, а не HKObserverQuery: у него видно, какие ответы несут изменения.
    /// Без якоря первый ответ это всё, что уже было, изменением он не считается. С якорем первый
    /// ответ это пришедшее с прошлого раза, пока приложение было свёрнуто. Якорь годится
    /// только с тем же `start`. Отбор с начала вчерашнего дня держит ответы маленькими.
    /// Последовательность заканчивается при отмене задачи или ошибке запроса.
    func updates(since start: Date, after anchor: HealthAnchor?) -> AsyncStream<HealthUpdate> {
        return AsyncStream { continuation in
            let task = Task {
                // Запрос собирается внутри задачи: дескриптор HealthKit не Sendable.
                let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
                let types: [HKSampleType] = [HKSeriesType.heartbeat(), HKQuantityType(.heartRateVariabilitySDNN),
                                             HKQuantityType(.restingHeartRate), HKCategoryType(.sleepAnalysis)]
                let descriptor = HKAnchoredObjectQueryDescriptor(
                    predicates: types.map { HKSamplePredicate<HKSample>.sample(type: $0, predicate: predicate) },
                    anchor: anchor?.value)
                var isKnownPlace = anchor != nil
                do {
                    for try await update in descriptor.results(for: store) {
                        let isEmpty = update.addedSamples.isEmpty && update.deletedObjects.isEmpty
                        continuation.yield(HealthUpdate(anchor: HealthAnchor(value: update.newAnchor),
                                                        hasChanges: isKnownPlace && !isEmpty))
                        isKnownPlace = true
                    }
                } catch {
                    // Слежение только ускоряет обновление: без него данные перечитает возврат в приложение.
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Перевод HealthKit в свои типы

    /// Общий запрос числовых значений. Без дескриптора сортировки: с key path он
    /// даёт предупреждение о Sendable в строгом режиме, сортирует HealthCheckSnapshot.
    private func quantityReadings(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit,
                                  from start: Date, to end: Date) async throws -> [HealthQuantityReading] {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier),
                                         predicate: Self.periodPredicate(from: start, to: end))],
            sortDescriptors: [],
            limit: nil)
        let samples = try await query.result(for: store)
        return samples.map { sample in
            HealthQuantityReading(
                start: sample.startDate,
                end: sample.endDate,
                value: sample.quantity.doubleValue(for: unit),
                source: Self.source(of: sample))
        }
    }

    /// Пустые опции: образец попадает в выборку, если его интервал пересекается
    /// с периодом (комментарий к HKQueryOptionNone в HKQuery.h). Так ночь,
    /// начавшаяся до начала периода, не теряется.
    private static func periodPredicate(from start: Date, to end: Date) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: start, end: end, options: [])
    }

    /// Источник образца: приложение (имя и bundle), тип устройства и версия ОС
    /// из sourceRevision, сведения об устройстве из device (может не быть).
    private static func source(of sample: HKSample) -> HealthSource {
        let revision = sample.sourceRevision
        let os = revision.operatingSystemVersion
        return HealthSource(
            name: revision.source.name,
            bundleIdentifier: revision.source.bundleIdentifier,
            productType: revision.productType,
            systemVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            deviceName: sample.device?.name,
            deviceModel: sample.device?.model,
            deviceHardware: sample.device?.hardwareVersion)
    }

    /// Сырое значение категории сна в стадию. Случай .asleep не пишем: это тот же
    /// raw 1, что asleepUnspecified, и он устарел с iOS 16.
    private static func sleepStage(rawValue: Int) -> SleepStage {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: rawValue) else {
            return .unknown(rawValue)
        }
        switch value {
        case .inBed: return .inBed
        case .asleepUnspecified: return .asleepUnspecified
        case .awake: return .awake
        case .asleepCore: return .asleepCore
        case .asleepDeep: return .asleepDeep
        case .asleepREM: return .asleepREM
        @unknown default: return .unknown(rawValue)
        }
    }
}
