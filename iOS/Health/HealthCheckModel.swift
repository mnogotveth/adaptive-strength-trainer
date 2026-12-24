// Модель экрана проверки данных «Здоровья»: порядок загрузки и состояние.
// Загрузка: разрешение, затем по очереди серии ударов, SDNN, пульс покоя, сон,
// затем разбор ударов новейших серий; итог собирается в HealthCheckSnapshot
// и в текст отчёта. HealthKit здесь не импортируется: всё через HealthDataReader.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import Observation

@MainActor
@Observable
final class HealthCheckModel {
    let reader: HealthDataReader
    /// Один календарь на модель, отчёт и экраны, чтобы даты везде совпадали.
    let calendar: Calendar
    let isHealthDataAvailable: Bool

    // Состояние полями, а не одним перечислением: при обновлении старый срез
    // остаётся на экране. Если бы List с .refreshable на время загрузки исчезал
    // из иерархии, задача обновления могла бы отмениться вместе с ним.
    private(set) var snapshot: HealthCheckSnapshot?
    private(set) var reportText = ""
    private(set) var isLoading = false
    private(set) var authorizationError: String?

    init(reader: HealthDataReader = .shared) {
        self.reader = reader
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        self.calendar = calendar
        self.isHealthDataAvailable = HealthDataReader.isHealthDataAvailable
    }

    #if DEBUG
    /// Демонстрационный режим: готовый срез, «Здоровье» не читается.
    private var isDemo = false

    convenience init(demoSnapshot: HealthCheckSnapshot) {
        self.init()
        snapshot = demoSnapshot
        reportText = HealthCheckReport.text(for: demoSnapshot, calendar: calendar)
        isDemo = true
    }
    #endif

    func load() async {
        #if DEBUG
        if isDemo { return }
        #endif
        // Повторное нажатие во время загрузки ничего не делает.
        guard isHealthDataAvailable, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            try await reader.requestReadAuthorization()
            authorizationError = nil
        } catch {
            authorizationError = "Не удалось запросить доступ: \(HealthReadFailure(error).message)"
            return
        }

        let periodEnd = Date()
        let periodStart = periodEnd.addingTimeInterval(-HealthCheckLimits.period)
        let reader = self.reader

        // По очереди, а не параллельно: так проще объяснить, а скорость здесь
        // не важна. Каждый раздел в своём Result, ошибка одного не ломает другие.
        let series = await Self.capture { try await reader.heartbeatSeries(from: periodStart, to: periodEnd) }
        let variability = await Self.capture {
            try await reader.heartRateVariabilitySDNN(from: periodStart, to: periodEnd)
        }
        let resting = await Self.capture { try await reader.restingHeartRate(from: periodStart, to: periodEnd) }
        let sleep = await Self.capture { try await reader.sleepSegments(from: periodStart, to: periodEnd) }

        // Удары читаются только для новейших серий: с «Историей ФП» серий
        // за неделю может быть сотни. Остальные разбираются по нажатию.
        var summaries: [UUID: Result<BeatIntervalSummary, HealthReadFailure>] = [:]
        if case .success(let list) = series {
            let newest = list.sorted { $0.start > $1.start }.prefix(HealthCheckLimits.summarizedSeries)
            for info in newest {
                let id = info.id
                summaries[id] = await Self.capture {
                    BeatIntervalSummary(beats: try await reader.heartbeats(inSeriesWith: id))
                }
            }
        }

        // Обновление отменили (например, список с .refreshable ушёл с экрана):
        // часть разделов тогда пришла ошибкой отмены. Старый срез честнее,
        // чем срез из обрывков; новое обновление прочитает всё заново.
        guard !Task.isCancelled else { return }

        let snapshot = HealthCheckSnapshot(
            generatedAt: Date(),
            periodStart: periodStart,
            periodEnd: periodEnd,
            appVersion: Self.appVersion,
            systemVersion: Self.systemVersion,
            heartbeatSeries: series,
            beatSummaries: summaries,
            heartRateVariability: variability,
            restingHeartRate: resting,
            sleep: sleep)
        self.snapshot = snapshot
        reportText = HealthCheckReport.text(for: snapshot, calendar: calendar)
    }

    /// Выполняет чтение и превращает ошибку в HealthReadFailure.
    private static func capture<Value: Sendable>(
        _ body: () async throws -> Value
    ) async -> Result<Value, HealthReadFailure> {
        do {
            return .success(try await body())
        } catch {
            return .failure(HealthReadFailure(error))
        }
    }

    /// "0.1 (1)": версия и номер сборки из Info.plist.
    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// "18.4.1"
    private static var systemVersion: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }
}
