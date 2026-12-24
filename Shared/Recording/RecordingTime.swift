import Foundation

// Время в записи.
//
// У часов две шкалы времени:
// - `CMLogItem.timestamp` у замеров движения: секунды с загрузки устройства;
// - даты `Date` у пульса из HealthKit: секунды реального времени.
// В файлах всё переводится в одну шкалу «секунды от начала сеанса» через
// якорь: пару чисел, снятых в момент начала сеанса два вызова подряд.
//
// Не подтверждено: что `CMLogItem.timestamp` идёт по той же шкале, что
// `ProcessInfo.systemUptime`. Документация Apple формулирует их по-разному
// («с загрузки» и «время бодрствования с перезапуска»). Для проверки на часах
// в meta.json пишется first_motion_latency_s (см. RecordingMeta.swift).

extension Recording {
    /// Якорь времени: дата реального времени и `ProcessInfo.systemUptime`,
    /// снятые в один момент (два вызова подряд). Этот момент и есть t = 0.
    ///
    /// Сырые значения не теряются: `timestamp = t + systemUptimeS`,
    /// `unix time = t + unixTimeS`.
    struct ClockAnchor: Codable, Equatable, Sendable {
        /// `Date().timeIntervalSince1970`, секунды.
        var unixTimeS: Double
        /// `ProcessInfo.processInfo.systemUptime`, секунды.
        var systemUptimeS: Double

        enum CodingKeys: String, CodingKey {
            case unixTimeS = "unix_time_s"
            case systemUptimeS = "system_uptime_s"
        }

        init(unixTimeS: Double, systemUptimeS: Double) {
            self.unixTimeS = unixTimeS
            self.systemUptimeS = systemUptimeS
        }

        init(date: Date, systemUptime: TimeInterval) {
            self.init(unixTimeS: date.timeIntervalSince1970, systemUptimeS: systemUptime)
        }

        var date: Date { Date(timeIntervalSince1970: unixTimeS) }

        /// Время сеанса для отметки по шкале «с загрузки» (замеры движения,
        /// нажатия кнопок). Может быть отрицательным: первый замер бывает снят
        /// чуть раньше якоря.
        func sessionTime(systemUptime: TimeInterval) -> Double {
            systemUptime - systemUptimeS
        }

        /// Время сеанса для даты реального времени (пульс).
        func sessionTime(date: Date) -> Double {
            date.timeIntervalSince1970 - unixTimeS
        }
    }

    /// Имя папки сеанса: `ГГГГ-ММ-ДД_чч-мм-сс_xxxxxx`, дата и время начала по
    /// местному времени часов, `xxxxxx` это первые 6 символов UUID сеанса в
    /// нижнем регистре.
    ///
    /// Двоеточий нет (их не любят Finder и Windows), сортировка по имени
    /// совпадает с сортировкой по времени, хвост из UUID разводит два сеанса,
    /// начатые в одну секунду или в повторившийся час при переводе часов.
    ///
    /// Через `Calendar`, а не `DateFormatter`: у календаря нет вопроса о
    /// локали вовсе (DateFormatter требует en_US_POSIX, Apple QA1480).
    /// Дробь секунды отбрасывается.
    static func sessionFolderName(start: Date, sessionID: UUID, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: start)
        let date = zeroPadded(c.year ?? 0, 4) + "-" + zeroPadded(c.month ?? 0, 2) + "-" + zeroPadded(c.day ?? 0, 2)
        let time = zeroPadded(c.hour ?? 0, 2) + "-" + zeroPadded(c.minute ?? 0, 2) + "-" + zeroPadded(c.second ?? 0, 2)
        let suffix = sessionID.uuidString.prefix(6).lowercased()
        return date + "_" + time + "_" + suffix
    }

    /// Целое с ведущими нулями до ширины `width` (для неотрицательных чисел).
    private static func zeroPadded(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
    }

    /// Дата в ISO 8601 с миллисекундами и поясом, например
    /// `2026-11-22T18:05:31.250+03:00`. Для человека: started_at и ended_at
    /// в meta.json. Миллисекунды форматтер округляет; точное время в якорях.
    ///
    /// Форматтер создаётся при каждом вызове: вызовов два за сеанс, и так не
    /// нужно думать, можно ли делить один форматтер между потоками.
    static func iso8601String(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }
}
