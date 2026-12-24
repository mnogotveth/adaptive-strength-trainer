// Задание на день на часах: хранит последнее верное и отметку «использовано».
// Разбор и выбор статуса в Shared (Transfer.parseAssignmentContext, AssignmentStatus.resolve,
// проверены самотестом), здесь только файлы и состояние экрана.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import SwiftUI

@MainActor
final class AssignmentStore: ObservableObject {
    @Published private(set) var assignment: DayAssignment?
    @Published private(set) var used: UsedAssignment?
    /// Почему план не прочитан или не сохранён.
    @Published private(set) var problem: String?

    /// nil: только в памяти (демонстрационный режим).
    private let folder: URL?

    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    init(folder: URL?) {
        self.folder = folder
        guard let folder else { return }
        switch PlanJSON.load(DayAssignment.self, at: Self.assignmentURL(folder)) {
        case .missing: break
        case .loaded(let document): assignment = document
        // Файл остаётся как есть: его заменит следующее верное задание.
        case .unreadable(let error): problem = Self.unreadableText(error)
        }
        // Нечитаемая отметка это «не использовано»: худшее, что будет, план предложат ещё раз.
        used = (try? Data(contentsOf: Self.usedURL(folder))).flatMap { try? JSONDecoder().decode(UsedAssignment.self, from: $0) }
    }

    func status(now: Date) -> AssignmentStatus {
        .resolve(assignment, used: used, now: now, calendar: .current)
    }

    /// Пришло с iPhone. Последнее принятое перечитывается при каждом запуске, поэтому
    /// то же самое задание приходит много раз.
    func receive(_ received: Transfer.ReceivedAssignment) {
        switch received {
        case .none:
            break
        case .unreadable(let error):
            // Прежнее верное задание остаётся и в файле, и на экране.
            problem = Self.unreadableText(error)
        case .assignment(let new):
            problem = nil
            guard new != assignment else { return }
            assignment = new
            guard let folder else { return }
            do {
                try PlanJSON.save(new, to: Self.assignmentURL(folder))
            } catch {
                problem = "План не сохранён на часах: \(error.localizedDescription)"
            }
        }
    }

    func markUsed(dayID: UUID, at date: Date) {
        let mark = UsedAssignment(dayID: dayID, date: date)
        used = mark
        guard let folder else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(mark).write(to: Self.usedURL(folder), options: .atomic)
        } catch {
            problem = "Отметка о тренировке не сохранена: \(error.localizedDescription)"
        }
    }

    private static func unreadableText(_ error: PlanJSON.FormatError) -> String {
        "План не прочитан: \(error.userText). Обновите оба приложения"
    }

    private static func assignmentURL(_ folder: URL) -> URL { folder.appendingPathComponent("assignment.json") }
    private static func usedURL(_ folder: URL) -> URL { folder.appendingPathComponent("assignment_used.json") }

    #if DEBUG
    init(demo assignment: DayAssignment?, used: UsedAssignment? = nil) {
        folder = nil
        self.assignment = assignment
        self.used = used
    }
    #endif
}
