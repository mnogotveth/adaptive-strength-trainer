import Foundation

// Когда пересчитывать готовность.
//
// Сон и вариабельность доходят с часов до iPhone не сразу, срока Apple не обещает. Поэтому
// «сегодня уже считали» не значит «посчитали по всем данным». Часов и HealthKit внутри нет:
// время и состояние передаёт модель, и правила проверяет самотест.

enum ReadinessRefresh {
    /// Возраст, после которого итог пора пересчитать, с. Выбор: часы пишут вариабельность раз
    /// в несколько часов, а загрузка читает около сотни серий.
    static let interval: TimeInterval = 600
    /// Пауза после неудачи или неполного чтения, с. Короче обычной: телефон могли просто заблокировать.
    static let retryInterval: TimeInterval = 60
    /// Сколько ждать тишины после нового образца, с: синхронизация приносит их пачкой.
    static let settleDelay: TimeInterval = 5

    /// - Parameters:
    ///   - calculatesItself: человек уже считал готовность сам. До этого приложение молчит:
    ///     окно разрешения «Здоровья» появляется только по кнопке.
    ///   - failedAt: когда не удалась последняя попытка; nil, если она удалась.
    ///   - trainingStarts: начала тренировок из записей с часов.
    static func isNeeded(calculatesItself: Bool, outcome: ReadinessOutcome?, failedAt: Date?,
                         trainingStarts: [Date], now: Date, calendar: Calendar) -> Bool {
        guard calculatesItself else { return false }
        let today = outcome.flatMap { calendar.isDate($0.startedAt, inSameDayAs: now) ? $0 : nil }
        // Раньше паузы после неудачи: такой тренировки прошлая попытка не видела.
        if let today, hasNewTraining(trainingStarts, known: today.trainingStarts, now: now, calendar: calendar) { return true }
        // Вчерашняя неудача новому дню не мешает.
        if let failedAt, calendar.isDate(failedAt, inSameDayAs: now) {
            return hasPassed(retryInterval, since: failedAt, now: now)
        }
        guard let today else { return true }
        return hasPassed(today.isComplete ? interval : retryInterval, since: today.startedAt, now: now)
    }

    /// Загрузка уже идёт. Нужна ли после неё ещё одна: пока она шла, наступил новый день, пришла
    /// сегодняшняя тренировка или приложение надолго замерло вместе с начатым чтением.
    /// - Parameters:
    ///   - startedAt: когда началась эта загрузка.
    ///   - knownTrainings: список тренировок, с которым она началась.
    static func needsAnotherLoad(startedAt: Date, knownTrainings: [Date], trainingStarts: [Date],
                                 now: Date, calendar: Calendar) -> Bool {
        !calendar.isDate(startedAt, inSameDayAs: now)
            || hasNewTraining(trainingStarts, known: knownTrainings, now: now, calendar: calendar)
            || hasPassed(interval, since: startedAt, now: now)
    }

    private static func hasNewTraining(_ starts: [Date], known: [Date], now: Date, calendar: Calendar) -> Bool {
        starts.contains { start in
            // Не точное равенство: после записи в файл последние знаки времени меняются.
            calendar.isDate(start, inSameDayAs: now) && !known.contains { abs($0.timeIntervalSince(start)) < 1 }
        }
    }

    /// Заменить ли прежний итог новым. Полный сегодняшний итог обрывками не заменяется.
    static func shouldReplace(_ old: ReadinessOutcome?, with new: ReadinessOutcome, calendar: Calendar) -> Bool {
        guard let old, calendar.isDate(old.startedAt, inSameDayAs: new.startedAt) else { return true }
        return new.isComplete || !old.isComplete
    }

    /// Придержать ли задание для часов: зоны на сегодня ещё нет, но она вот-вот будет.
    /// Иначе часы получили бы сегодняшний план без поправки, и он бы там остался, если
    /// приложение сразу закрыли. Попытка закончилась: держать больше нечего.
    ///
    /// - Parameter isComplete: полон ли прежний итог. Зоны нет из-за сбоя чтения: идущая загрузка
    ///   может её дать, ждём. Зоны нет, потому что норма набирается: новая загрузка этого не изменит.
    static func isAssignmentHeld(readiness: TodayReadiness, isComplete: Bool, isLoading: Bool, calculatesItself: Bool,
                                 attemptedAt: Date?, now: Date, calendar: Calendar) -> Bool {
        if readiness == .insufficientData { return isLoading && !isComplete }
        guard readiness == .notCalculated else { return false }
        if isLoading { return true }
        let attemptedToday = attemptedAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        return calculatesItself && !attemptedToday
    }

    /// Момент «из будущего» (часы перевели назад) тоже повод считать заново: иначе ждали бы неизвестно сколько.
    private static func hasPassed(_ interval: TimeInterval, since start: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(start)
        return age < 0 || age >= interval
    }
}

/// За какой момент числа на экране.
enum ReadinessFreshness {
    /// Столько дней без замеров, и об этом пора сказать отдельно. Вчерашний замер обычен:
    /// утренний мог ещё не дойти до телефона.
    static let staleDays = 2

    /// «Обновлено в 8:10, замер HRV сегодня в 6:40.» Внутри момента пробелы неразрывные: иначе
    /// «в 6:40» остаётся одно на второй строке.
    static func text(startedAt: Date, lastHRV: Date?, now: Date, calendar: Calendar) -> String {
        let isToday = calendar.isDate(startedAt, inSameDayAs: now)
        let updated = "Обновлено \(isToday ? "в \(time(startedAt, calendar))" : moment(startedAt, now: now, calendar: calendar))"
        // Замеров нет: об этом говорит сама карточка, повторять незачем.
        guard let lastHRV else { return updated + "." }
        let measured = moment(lastHRV, now: now, calendar: calendar).replacingOccurrences(of: " ", with: "\u{00A0}")
        return updated + ", замер HRV \(measured)."
    }

    /// Предупреждение о старых замерах; nil, если они свежие или их нет вовсе (об этом говорит карточка).
    static func staleWarning(lastHRV: Date?, now: Date, calendar: Calendar) -> String? {
        guard let lastHRV else { return nil }
        let days = -ReadinessDays.dayOffset(of: lastHRV, from: now, calendar: calendar)
        guard days >= staleDays else { return nil }
        return "Замеров HRV нет уже \(PlanText.days(days)), оценка по более ранним. Надевайте часы на ночь."
    }

    /// «сегодня в 6:40», «вчера в 5:05», «20 декабря».
    static func moment(_ date: Date, now: Date, calendar: Calendar) -> String {
        let time = time(date, calendar)
        switch ReadinessDays.dayOffset(of: date, from: now, calendar: calendar) {
        case 0: return "сегодня в \(time)"
        case -1: return "вчера в \(time)"
        default:
            let parts = calendar.dateComponents([.month, .day], from: date)
            return "\(parts.day ?? 0) \(months[((parts.month ?? 1) - 1) % 12])"
        }
    }

    private static func time(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return "\(parts.hour ?? 0):" + String(format: "%02d", parts.minute ?? 0)
    }

    private static let months = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля",
                                 "августа", "сентября", "октября", "ноября", "декабря"]
}
