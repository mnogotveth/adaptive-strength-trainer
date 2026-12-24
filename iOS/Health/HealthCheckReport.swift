// Срез данных экрана проверки, форматирование чисел и дат и текст отчёта,
// который пользователь пересылает кнопкой «Поделиться отчётом».
// Экран и отчёт строят строки одними помощниками HealthCheckFormat, поэтому
// то, что видно на экране, совпадает с тем, что придёт в сообщении.
// Только Foundation, строгий Swift 6; потом переедет в Shared/.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation

enum HealthCheckLimits {
    /// Ровно 7 суток в секундах, без календаря: просто объяснить, а сдвиг
    /// на час при переходе на летнее время для проверки не важен.
    static let period: TimeInterval = 7 * 86_400
    /// Для скольких новейших серий читать удары при загрузке. Обычный режим
    /// часов: серия примерно раз в 4 часа, 20 серий покрывают 3-4 суток.
    static let summarizedSeries = 20
    /// Сколько последних значений SDNN показывать списком.
    static let recentSDNN = 10
}

/// Всё, что экран прочитал за один раз. Каждый раздел хранит свой Result:
/// ошибка одного раздела не мешает показать остальные.
struct HealthCheckSnapshot: Sendable {
    let generatedAt: Date
    let periodStart: Date
    let periodEnd: Date
    let appVersion: String
    let systemVersion: String
    let heartbeatSeries: Result<[HeartbeatSeriesInfo], HealthReadFailure>    // новые первыми
    let beatSummaries: [UUID: Result<BeatIntervalSummary, HealthReadFailure>]
    let heartRateVariability: Result<[HealthQuantityReading], HealthReadFailure> // новые первыми
    let restingHeartRate: Result<[HealthQuantityReading], HealthReadFailure>     // новые первыми
    let sleep: Result<[SleepSegment], HealthReadFailure>                         // по возрастанию start

    /// Принимает списки в любом порядке и сортирует их, как подписано выше.
    /// Сортировка здесь, а не в запросе HealthKit: дескриптор сортировки
    /// с key path даёт предупреждение о Sendable в строгом режиме, а порядок
    /// без него HealthKit не обещает.
    init(generatedAt: Date, periodStart: Date, periodEnd: Date, appVersion: String,
         systemVersion: String,
         heartbeatSeries: Result<[HeartbeatSeriesInfo], HealthReadFailure>,
         beatSummaries: [UUID: Result<BeatIntervalSummary, HealthReadFailure>],
         heartRateVariability: Result<[HealthQuantityReading], HealthReadFailure>,
         restingHeartRate: Result<[HealthQuantityReading], HealthReadFailure>,
         sleep: Result<[SleepSegment], HealthReadFailure>) {
        self.generatedAt = generatedAt
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.appVersion = appVersion
        self.systemVersion = systemVersion
        self.heartbeatSeries = heartbeatSeries.map { $0.sorted { $0.start > $1.start } }
        self.beatSummaries = beatSummaries
        self.heartRateVariability = heartRateVariability.map { $0.sorted { $0.start > $1.start } }
        self.restingHeartRate = restingHeartRate.map { $0.sorted { $0.start > $1.start } }
        self.sleep = sleep.map { $0.sorted { $0.start < $1.start } }
    }
}

/// Сколько образцов раздела пришло от одного источника.
struct HealthSourceCount: Sendable, Equatable, Identifiable {
    let source: HealthSource
    let count: Int
    var id: HealthSource { source }

    /// По убыванию числа, при равенстве по fullDescription (порядок не зависит
    /// от словаря, отчёты одного дня совпадают построчно).
    static func counts(of sources: [HealthSource]) -> [HealthSourceCount] {
        var counts: [HealthSource: Int] = [:]
        for source in sources {
            counts[source, default: 0] += 1
        }
        return counts
            .map { HealthSourceCount(source: $0.key, count: $0.value) }
            .sorted { a, b in
                a.count != b.count ? a.count > b.count : a.source.fullDescription < b.source.fullDescription
            }
    }
}

/// Помощники форматирования для экрана и отчёта.
/// Даты собираются из компонентов календаря и String(format:), без DateFormatter
/// и Date.FormatStyle: результат не зависит от языка и версии системы,
/// а статический DateFormatter не Sendable и в Swift 6 даёт ошибку.
enum HealthCheckFormat {
    /// "22.11.2026 07:05"
    static func fullDateTime(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%02ld.%02ld.%04ld %02ld:%02ld",
                      c.day ?? 0, c.month ?? 0, c.year ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    /// "22.11.2026 07:05:09"
    static func dateTimeSeconds(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.second], from: date)
        return fullDateTime(date, calendar: calendar) + String(format: ":%02ld", c.second ?? 0)
    }

    /// "22.11 07:05"
    static func dayTime(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "%02ld.%02ld %02ld:%02ld", c.day ?? 0, c.month ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    /// "22.11"
    static func day(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return String(format: "%02ld.%02ld", c.day ?? 0, c.month ?? 0)
    }

    /// "с 15.11.2026 07:05 по 22.11.2026 07:05"
    static func period(from start: Date, to end: Date, calendar: Calendar) -> String {
        "с \(fullDateTime(start, calendar: calendar)) по \(fullDateTime(end, calendar: calendar))"
    }

    /// "61 с"
    static func seconds(_ value: TimeInterval) -> String {
        guard let n = roundedInt(value) else { return "? с" }
        return "\(n) с"
    }

    /// "29 с", "45 мин", "1 ч 01 мин". До 59,5 с секунды, дальше целые минуты.
    static func duration(_ value: TimeInterval) -> String {
        if value < 59.5 {
            return seconds(value)
        }
        guard let minutes = roundedInt(value / 60) else { return "? с" }
        if minutes < 60 {
            return "\(minutes) мин"
        }
        return "\(minutes / 60) ч " + String(format: "%02ld", minutes % 60) + " мин"
    }

    /// "45,3". Запятая, как принято в русском тексте.
    static func decimal(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// "Ошибка чтения: …"
    static func readError(_ failure: HealthReadFailure) -> String {
        "Ошибка чтения: \(failure.message)"
    }

    /// "ударов 75 / 75; пропусков 0; интервалов 74: 700 / 845 / 1020 мс"
    /// (прочитано / по HealthKit; мин / медиана / макс без дробной части).
    static func beatSummary(_ summary: BeatIntervalSummary, reportedBeatCount: Int) -> String {
        var text = "ударов \(summary.beatCount) / \(reportedBeatCount); "
            + "пропусков \(summary.gapCount); интервалов \(summary.intervalCount)"
        if let low = summary.minIntervalMs, let mid = summary.medianIntervalMs, let high = summary.maxIntervalMs {
            text += ": \(decimal(low, digits: 0)) / \(decimal(mid, digits: 0)) / \(decimal(high, digits: 0)) мс"
        }
        if summary.nonIncreasingCount > 0 {
            text += "; время не растёт: \(summary.nonIncreasingCount)"
        }
        return text
    }

    /// Строка одного удара на экране серии:
    /// "№ 1: 0,512 с", "№ 2: 1,357 с; 845 мс", "№ 7: 6,010 с; перед ударом пропуск",
    /// "№ 9: 7,000 с; время не растёт (0 мс)". number считается с 1.
    static func beatLine(number: Int, beat: Heartbeat, step: BeatStep) -> String {
        let head = "№ \(number): \(decimal(beat.timeSinceSeriesStart, digits: 3)) с"
        switch step {
        case .first: return head
        case .gap: return head + "; перед ударом пропуск"
        case .interval(let ms): return head + "; \(decimal(ms, digits: 0)) мс"
        case .nonIncreasing(let ms): return head + "; время не растёт (\(decimal(ms, digits: 0)) мс)"
        }
    }

    /// "Ночь на 22.11: с 21.11 23:10 по 22.11 07:05"
    static func nightTitle(_ night: SleepNightSummary, calendar: Calendar) -> String {
        "Ночь на \(day(night.night, calendar: calendar)): "
            + "с \(dayTime(night.earliestStart, calendar: calendar)) по \(dayTime(night.latestEnd, calendar: calendar))"
    }

    /// "базовый сон (asleepCore) 4 ч 30 мин, интервалов 2"
    static func stageTotal(_ total: SleepNightSummary.StageTotal) -> String {
        "\(total.stage.label) \(duration(total.seconds)), интервалов \(total.count)"
    }

    /// Округление до целого без падения: Int(Double.nan) остановил бы приложение,
    /// а экран проверки должен пережить любые данные.
    private static func roundedInt(_ value: Double) -> Int? {
        let rounded = value.rounded()
        guard rounded.isFinite, abs(rounded) < 1e15 else { return nil }
        return Int(rounded)
    }
}

/// Текст отчёта. Обычный текст: строки через "\n", разделы через пустую строку,
/// пункты списков начинаются с "- ". Шаблон: постановка 104, раздел 3.8.
enum HealthCheckReport {
    /// Пометка пустого раздела. HealthKit не сообщает приложению о запрете
    /// чтения, поэтому «нет данных» и «нет доступа» неразличимы.
    static let emptySection = "Нет данных или нет доступа."
    static let overlapNote = "Суммы не объединяют пересечения: перекрывающиеся интервалы считаются дважды."

    static func text(for snapshot: HealthCheckSnapshot, calendar: Calendar) -> String {
        let f = HealthCheckFormat.self
        var lines: [String] = []
        lines.append("Проверка данных «Здоровья», приложение «Тренер» \(snapshot.appVersion), iOS \(snapshot.systemVersion)")
        lines.append("Сформирован: \(f.fullDateTime(snapshot.generatedAt, calendar: calendar)), "
                     + "часовой пояс \(calendar.timeZone.identifier)")
        lines.append("Период: \(f.period(from: snapshot.periodStart, to: snapshot.periodEnd, calendar: calendar))")
        // Сформулировано иначе, чем emptySection: в отчёте без данных пометка
        // emptySection встречается ровно по разу на раздел.
        lines.append("HealthKit не сообщает, запрещено ли чтение, поэтому пустой раздел не доказывает, что данных нет.")
        lines.append("")
        lines += seriesSection(snapshot, calendar: calendar)
        lines.append("")
        lines += section(title: "2. Вариабельность пульса SDNN (heartRateVariabilitySDNN)",
                         result: snapshot.heartRateVariability, source: { $0.source }) { items in
            let shown = items.prefix(HealthCheckLimits.recentSDNN)
            return ["Последние \(shown.count):"] + shown.map { reading in
                "- \(f.dayTime(reading.start, calendar: calendar)); "
                    + "\(f.decimal(reading.value, digits: 1)) мс; \(reading.source.shortLabel)"
            }
        }
        lines.append("")
        lines += section(title: "3. Пульс покоя (restingHeartRate)",
                         result: snapshot.restingHeartRate, source: { $0.source }) { items in
            items.map { reading in
                "- \(f.dayTime(reading.start, calendar: calendar)); "
                    + "\(f.decimal(reading.value, digits: 0)) уд/мин; \(reading.source.shortLabel)"
            }
        }
        lines.append("")
        lines += section(title: "4. Сон (sleepAnalysis)", totalLabel: "Интервалов за период",
                         result: snapshot.sleep, source: { $0.source }) { items in
            var body: [String] = []
            for night in SleepNightSummary.group(items, calendar: calendar) {
                body.append(f.nightTitle(night, calendar: calendar))
                for totals in night.sources {
                    let stages = totals.stages.map(f.stageTotal).joined(separator: "; ")
                    body.append("- \(totals.source.shortLabel): \(stages)")
                }
            }
            body.append(overlapNote)
            return body
        }
        return lines.joined(separator: "\n")
    }

    private static func seriesSection(_ snapshot: HealthCheckSnapshot, calendar: Calendar) -> [String] {
        let f = HealthCheckFormat.self
        return section(title: "1. Серии межударных интервалов (HKHeartbeatSeriesSample)",
                       result: snapshot.heartbeatSeries, source: { $0.source }) { items in
            let shown = items.prefix(HealthCheckLimits.summarizedSeries)
            var body = ["Последние \(shown.count): начало; длительность; ударов прочитано / по HealthKit; "
                        + "пропусков; интервалы без пропуска мин / медиана / макс"]
            for info in shown {
                let head = "- \(f.dayTime(info.start, calendar: calendar)); "
                    + f.seconds(info.end.timeIntervalSince(info.start))
                let middle: String
                switch snapshot.beatSummaries[info.id] {
                case .success(let summary)?:
                    middle = f.beatSummary(summary, reportedBeatCount: info.reportedBeatCount)
                case .failure(let failure)?:
                    middle = "удары не прочитаны: \(failure.message)"
                case nil:
                    // Модель разбирает все показанные серии, сюда попадать не должны.
                    middle = "удары не разбирались, по HealthKit \(info.reportedBeatCount)"
                }
                body.append("\(head); \(middle); \(info.source.shortLabel)")
            }
            if items.count > shown.count {
                body.append("Ещё без разбора ударов: \(items.count - shown.count)")
            }
            return body
        }
    }

    /// Общий вид раздела: заголовок; при ошибке строка ошибки; при пустом списке
    /// «Всего: 0» и emptySection; иначе «Всего», источники и строки раздела.
    private static func section<Item>(title: String,
                                      totalLabel: String = "Всего за период",
                                      result: Result<[Item], HealthReadFailure>,
                                      source: (Item) -> HealthSource,
                                      body: ([Item]) -> [String]) -> [String] {
        var lines = [title]
        switch result {
        case .failure(let failure):
            lines.append(HealthCheckFormat.readError(failure))
        case .success(let items):
            lines.append("\(totalLabel): \(items.count)")
            if items.isEmpty {
                lines.append(emptySection)
            } else {
                lines.append("Источники:")
                for entry in HealthSourceCount.counts(of: items.map(source)) {
                    lines.append("- \(entry.source.fullDescription): \(entry.count)")
                }
                lines += body(items)
            }
        }
        return lines
    }
}
