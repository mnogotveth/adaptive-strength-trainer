import Foundation

// meta.json: описание сеанса и список файлов.
//
// Пишется последним, после закрытия всех CSV, потому что в нём размеры
// файлов; себя в списке файлов не перечисляет. Ключи в snake_case (удобно в
// Python), JSON с отступами и сортировкой ключей, чтобы файл было удобно
// читать и сравнивать. Все ключи пишутся всегда, неизвестное значение пишется
// как null: в каждом файле одинаковый набор ключей, в pandas одинаковые столбцы.

extension Recording {
    /// Один CSV-файл сеанса в meta.json.
    struct FileInfo: Codable, Equatable, Sendable {
        var name: String
        /// Размер файла в байтах (по нему iPhone проверяет, что файл дошёл целым).
        var bytes: Int
        /// Строк данных без заголовка.
        var rows: Int
        /// Строк, которые писатель не смог записать честно (например, время NaN).
        var skippedRows: Int

        enum CodingKeys: String, CodingKey {
            case name, bytes, rows
            case skippedRows = "skipped_rows"
        }
    }

    /// Описание сеанса. Codable добавляется в extension ниже: свой
    /// `init(from:)` в теле структуры убрал бы поэлементный инициализатор,
    /// нужный коду часов и самотесту.
    struct Meta: Equatable, Sendable {
        var formatVersion: Int
        /// `UUID.uuidString` (верхний регистр).
        var sessionID: UUID
        var folderName: String
        /// `TimeZone.identifier` часов, например Europe/Moscow.
        var timeZoneIdentifier: String
        var startAnchor: ClockAnchor
        /// Такой же якорь в конце сеанса. По двум якорям видно расхождение
        /// шкал: drift = (end.unix - start.unix) - (end.uptime - start.uptime).
        var endAnchor: ClockAnchor?
        /// `systemUptime` в момент вызова обработчика с первым замером минус
        /// `timestamp` этого замера. Проверка на часах, что шкалы совпадают:
        /// ожидаем небольшое положительное число (предположение, не проверено).
        var firstMotionLatencyS: Double?
        /// Идентификатор модели, например Watch5,9.
        var deviceModel: String?
        var osVersion: String?
        var appVersion: String?
        var requestedMotionHz: Double
        var motionRate: SampleRateSummary?
        /// Заряд 0...1 (см. `normalizedBatteryLevel`).
        var batteryStart: Double?
        var batteryEnd: Double?
        /// `CMBatchedSensorManager.isAccelerometerSupported` и
        /// `isDeviceMotionSupported`: на SE 1 ожидаем false, но это не
        /// проверялось (docs/research/apple-platform.md, раздел 4).
        var batchedAccelerometerSupported: Bool?
        var batchedDeviceMotionSupported: Bool?
        var files: [FileInfo]
    }

    /// meta.json как байты: отступы и сортировка ключей. Без экранирования
    /// косой черты: иначе пояс выглядел бы как "Europe\/Moscow" (это
    /// допустимый JSON, но читать неудобно).
    static func encodeMeta(_ meta: Meta) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(meta)
    }

    /// Разбор meta.json. Сначала достаётся только format_version: файл другой
    /// версии может быть устроен иначе, и тогда понятная ошибка о версии лучше
    /// невнятной ошибки декодера. Неизвестные ключи игнорируются (будущие
    /// версии могут добавлять поля), отсутствующий необязательный ключ даёт nil.
    static func decodeMeta(_ data: Data) throws -> Meta {
        let decoder = JSONDecoder()
        let version: Int
        do {
            version = try decoder.decode(MetaVersionProbe.self, from: data).formatVersion
        } catch {
            throw FormatError.invalidMeta(String(describing: error))
        }
        guard version == formatVersion else {
            throw FormatError.unsupportedFormatVersion(found: version, supported: formatVersion)
        }
        do {
            return try decoder.decode(Meta.self, from: data)
        } catch {
            throw FormatError.invalidMeta(String(describing: error))
        }
    }

    /// Только версия формата, без остального файла.
    private struct MetaVersionProbe: Decodable {
        let formatVersion: Int
        enum CodingKeys: String, CodingKey {
            case formatVersion = "format_version"
        }
    }
}

extension Recording.Meta: Codable {
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case sessionID = "session_id"
        case folderName = "folder_name"
        case timeZoneIdentifier = "time_zone"
        case startAnchor = "start_anchor"
        case endAnchor = "end_anchor"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case firstMotionLatencyS = "first_motion_latency_s"
        case deviceModel = "device_model"
        case osVersion = "os_version"
        case appVersion = "app_version"
        case requestedMotionHz = "requested_motion_hz"
        case motionRate = "motion_rate"
        case batteryStart = "battery_start"
        case batteryEnd = "battery_end"
        case batchedAccelerometerSupported = "batched_accelerometer_supported"
        case batchedDeviceMotionSupported = "batched_device_motion_supported"
        case files
    }

    /// Все ключи пишутся всегда: `encode` с nil пишет null. started_at и
    /// ended_at выводятся из якорей и пояса для человека; при разборе они не
    /// читаются, источник правды якоря.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let zone = TimeZone(identifier: timeZoneIdentifier) ?? TimeZone(secondsFromGMT: 0)!
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(sessionID, forKey: .sessionID)
        try c.encode(folderName, forKey: .folderName)
        try c.encode(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try c.encode(startAnchor, forKey: .startAnchor)
        try c.encode(endAnchor, forKey: .endAnchor)
        try c.encode(Recording.iso8601String(startAnchor.date, timeZone: zone), forKey: .startedAt)
        try c.encode(endAnchor.map { Recording.iso8601String($0.date, timeZone: zone) }, forKey: .endedAt)
        try c.encode(Recording.finiteOrNil(firstMotionLatencyS), forKey: .firstMotionLatencyS)
        try c.encode(deviceModel, forKey: .deviceModel)
        try c.encode(osVersion, forKey: .osVersion)
        try c.encode(appVersion, forKey: .appVersion)
        try c.encode(requestedMotionHz, forKey: .requestedMotionHz)
        try c.encode(motionRate, forKey: .motionRate)
        try c.encode(Recording.finiteOrNil(batteryStart), forKey: .batteryStart)
        try c.encode(Recording.finiteOrNil(batteryEnd), forKey: .batteryEnd)
        try c.encode(batchedAccelerometerSupported, forKey: .batchedAccelerometerSupported)
        try c.encode(batchedDeviceMotionSupported, forKey: .batchedDeviceMotionSupported)
        try c.encode(files, forKey: .files)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            formatVersion: try c.decode(Int.self, forKey: .formatVersion),
            sessionID: try c.decode(UUID.self, forKey: .sessionID),
            folderName: try c.decode(String.self, forKey: .folderName),
            timeZoneIdentifier: try c.decode(String.self, forKey: .timeZoneIdentifier),
            startAnchor: try c.decode(Recording.ClockAnchor.self, forKey: .startAnchor),
            endAnchor: try c.decodeIfPresent(Recording.ClockAnchor.self, forKey: .endAnchor),
            firstMotionLatencyS: try c.decodeIfPresent(Double.self, forKey: .firstMotionLatencyS),
            deviceModel: try c.decodeIfPresent(String.self, forKey: .deviceModel),
            osVersion: try c.decodeIfPresent(String.self, forKey: .osVersion),
            appVersion: try c.decodeIfPresent(String.self, forKey: .appVersion),
            requestedMotionHz: try c.decode(Double.self, forKey: .requestedMotionHz),
            motionRate: try c.decodeIfPresent(Recording.SampleRateSummary.self, forKey: .motionRate),
            batteryStart: try c.decodeIfPresent(Double.self, forKey: .batteryStart),
            batteryEnd: try c.decodeIfPresent(Double.self, forKey: .batteryEnd),
            batchedAccelerometerSupported: try c.decodeIfPresent(Bool.self, forKey: .batchedAccelerometerSupported),
            batchedDeviceMotionSupported: try c.decodeIfPresent(Bool.self, forKey: .batchedDeviceMotionSupported),
            files: try c.decode([Recording.FileInfo].self, forKey: .files)
        )
    }
}
