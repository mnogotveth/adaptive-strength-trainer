import Foundation

// Задание на день едет с iPhone на часы через applicationContext. Система хранит только последнее
// состояние, а нам больше и не нужно: вчерашнее задание после сегодняшнего бесполезно.
// Здесь сборка и разбор словаря, край только вызывает WCSession.

extension Transfer {
    /// Договор между двумя приложениями: менять только вместе (самотест закрепляет строку).
    static let assignmentKey = "assignment"

    enum ReceivedAssignment: Equatable, Sendable {
        /// Ключа нет: контекст пустой (iPhone ещё ничего не передавал) или чужой.
        case none
        case assignment(DayAssignment)
        case unreadable(PlanJSON.FormatError)
    }

    /// Время отправки. Часы его не читают, оно нужно, чтобы повтор отличался от прошлой
    /// отправки: словарь, равный прежнему, система молча не передаёт, и часы с заново
    /// поставленным приложением остались бы без плана (docs/research/watchconnectivity.md).
    static let sentAtKey = "sent_at"

    /// Документ это одно значение Data, а не россыпь ключей: версия формата и проверка
    /// ограничений тогда те же, что у файла.
    static func assignmentContext(_ assignment: DayAssignment, sentAt: Date) throws -> [String: Any] {
        [assignmentKey: try PlanJSON.encode(assignment), sentAtKey: sentAt]
    }

    static func parseAssignmentContext(_ context: [String: Any]) -> ReceivedAssignment {
        guard let value = context[assignmentKey] else { return .none }
        guard let data = value as? Data else {
            return .unreadable(.notJSON("под ключом \(assignmentKey) не данные"))
        }
        do {
            return .assignment(try PlanJSON.decode(DayAssignment.self, from: data))
        } catch let error as PlanJSON.FormatError {
            return .unreadable(error)
        } catch {
            return .unreadable(.invalid(error.localizedDescription))
        }
    }
}

/// Состояние связи с часами в своём типе: `WCSession` в `Shared/` недоступен.
enum WatchLink: Sendable, Equatable {
    case unsupported
    /// Сеанс связи ещё не активирован.
    case inactive
    case notPaired
    case appNotInstalled
    case ready
}

/// Что iPhone передаёт на часы и что уже передал.
///
/// Отдельная чистая структура, потому что ошибиться здесь легко, а увидеть ошибку трудно:
/// часы молча остаются без плана, а iPhone уверяет, что план передаётся.
struct AssignmentOutbox: Sendable, Equatable {
    enum Step: Sendable, Equatable {
        /// Ждём: задания нет или связь не готова.
        case wait
        /// Передать нельзя, причина уже текстом для экрана.
        case refuse(String)
        /// То же самое сегодня уже передано.
        case alreadySent
        case send(DayAssignment)
    }

    /// Последнее задание, которое нужно часам: до активации связи его передать нельзя.
    var pending: DayAssignment?
    /// Последнее переданное системе. Верно, только пока на часах то же самое приложение.
    private(set) var sent: DayAssignment?

    /// Связь сначала, сравнение с переданным потом: после удаления приложения с часов
    /// переданное вместе с ним пропало, и «уже передано» было бы неправдой.
    mutating func nextStep(link: WatchLink, calendar: Calendar) -> Step {
        switch link {
        case .ready: break
        case .unsupported:
            return .refuse("связь с часами на этом устройстве недоступна")
        case .inactive:
            sent = nil
            return .wait
        case .notPaired:
            sent = nil
            return .refuse("часы не подключены к этому iPhone")
        case .appNotInstalled:
            sent = nil
            return .refuse("на часах нет приложения «Тренер»")
        }
        guard let pending else { return .wait }
        // Дата сравнивается отдельно: вчерашнее задание с тем же содержанием часы
        // считают устаревшим, поэтому утром его нужно передать заново.
        if let sent, sent.hasSameContent(as: pending),
           calendar.isDate(sent.createdAt, inSameDayAs: pending.createdAt) {
            return .alreadySent
        }
        return .send(pending)
    }

    mutating func markSent(_ assignment: DayAssignment) { sent = assignment }

    /// Часы сменились, приложение на них поставили или удалили. Что именно, система не
    /// говорит, а лишняя отправка около 1 КБ безвредна.
    mutating func watchChanged() { sent = nil }
}
