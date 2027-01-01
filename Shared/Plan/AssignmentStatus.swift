import Foundation

// Что часам делать с полученным заданием.
// Задание приходит, только когда открыто приложение на iPhone, поэтому на часах легко
// оказывается вчерашнее или уже выполненное.

/// Отметка «задание использовано»: ставится после первого сохранённого рабочего подхода
/// по плану. Начатая по ошибке пустая тренировка задание не тратит.
struct UsedAssignment: Codable, Sendable, Equatable {
    var dayID: UUID
    var date: Date
}

enum AssignmentStatus: Sendable, Equatable {
    case none
    /// План с весами на сегодня.
    case today(DayAssignment)
    /// План не сегодняшний: веса плановые, готовность не учтена.
    case outdated(DayAssignment)
    /// По этому заданию уже тренировались.
    case used(DayAssignment)

    static func resolve(_ assignment: DayAssignment?, used: UsedAssignment?,
                        now: Date, calendar: Calendar) -> AssignmentStatus {
        guard let assignment else { return .none }
        let isFromToday = calendar.isDate(assignment.createdAt, inSameDayAs: now)
        // Готовность говорит только о своём утре: к другому дню её не применяем.
        let shown = isFromToday ? assignment : assignment.withoutReadiness
        // «Или в тот же день»: iPhone пересылает задание при каждом открытии, и после
        // тренировки приходит то же самое с более поздним временем. Записи до iPhone
        // могли ещё не дойти, и он предлагает тот же день снова.
        if let used, used.dayID == assignment.dayID,
           assignment.createdAt <= used.date || calendar.isDate(assignment.createdAt, inSameDayAs: used.date) {
            return .used(shown)
        }
        return isFromToday ? .today(shown) : .outdated(shown)
    }
}

extension DayAssignment {
    /// Готовность снизила хотя бы один вес. По весам, а не по зоне: маленький вес после
    /// округления до блинов мог не измениться, и обещать облегчение было бы неправдой.
    var isLightened: Bool { exercises.contains { $0.weightKg < $0.planWeightKg } }

    /// В красной зоне приложение советует отдых, но не запрещает: веса (около половины
    /// плановых) остаются для того, кто всё равно пойдёт. Решение пользователя 2026-12-22.
    var advisesRest: Bool { readinessZone == ReadinessZone.red.code }

    /// Пометка под названием дня на часах: почему сегодня не обычный план.
    var dayNote: String? {
        if advisesRest { return ReadinessZone.red.hint }
        return isLightened ? "Облегчённый день" : nil
    }

    /// Пометка у сегодняшнего плана на экране старта. Без зоны веса плановые, и об этом надо
    /// сказать: иначе план выглядит так, будто готовность проверили и всё хорошо.
    var startNote: String? { readinessZone == nil ? "Готовность не учтена" : dayNote }

    /// То же задание с плановыми весами: ни зоны, ни множителя, ни чисел.
    var withoutReadiness: DayAssignment {
        var copy = self
        copy.readinessZone = nil
        copy.readinessNumbers = nil
        copy.readinessMultiplier = 1
        for index in copy.exercises.indices {
            copy.exercises[index].weightKg = copy.exercises[index].planWeightKg
        }
        return copy
    }

    /// Сравнение без createdAt: нужна ли новая отправка. Время создания меняется при каждом
    /// пересчёте экрана, и со сравнением целиком отправка шла бы постоянно.
    func hasSameContent(as other: DayAssignment) -> Bool {
        var copy = other
        copy.createdAt = createdAt
        return self == copy
    }

    /// Задание на следующую тренировку. Одна функция и для карточки «Сегодня», и для
    /// отправки на часы: иначе телефон и часы могли бы показать разное.
    static func next(program: TrainingProgram, records: [Recording.SessionOverview],
                     readiness: TodayReadiness, now: Date) -> DayAssignment? {
        guard let day = ProgramCycle.nextDay(in: program, sessions: records.compactMap(CompletedSession.init)) else {
            return nil
        }
        return make(day: day, readiness: readiness, now: now, customExercises: program.activeCustomExercises)
    }
}
