import Foundation

// Что часы говорят пользователю о передаче записи и когда им можно начинать досылку.
// Это решения без WatchConnectivity, поэтому они здесь и проверяются самотестом;
// `SessionSender` и корневой вид часов их только вызывают.

extension Transfer {
    /// Можно ли начинать досылку при выходе приложения часов на экран.
    ///
    /// Приложение становится активным при каждом подъёме запястья, в том числе посреди
    /// тренировки. Досылка тогда просматривает папки записей и ставит большие файлы в
    /// очередь, пока идёт запись движения: это лишняя работа в самый неудобный момент.
    /// Поэтому досылка начинается только вне тренировки; по её окончании она запускается сама.
    static func canStartSending(during phase: WatchFlow.Phase) -> Bool {
        switch phase {
        case .notStarted, .finished: true
        case .betweenSets, .inSet, .labeling: false
        }
    }

    /// Строки о передаче записи для экрана итога на часах.
    ///
    /// «Отправка... может идти несколько минут» пишется, только если файлы действительно
    /// стоят в очереди системы. Если очередь пуста (например, после ошибки передачи), экран
    /// не обещает того, чего не происходит: он говорит, что не отправлено и когда будет повтор.
    /// Текст ошибки показывается везде, кроме «Передано».
    ///
    /// - Parameters:
    ///   - plan: план досылки папки; nil, если папки ещё нет в планах.
    ///   - isActivated: связь с iPhone активирована.
    ///   - lastError: последняя ошибка отправки.
    static func statusLines(plan: SendPlan?, isActivated: Bool, lastError: String?) -> [String] {
        let errorLines = lastError.map { [$0] } ?? []
        guard let plan else {
            return ["Ждёт отправки на iPhone"] + errorLines
        }
        var lines: [String] = []
        switch plan.status {
        case .delivered:
            // «Передано» значит: о каждом файле сообщила система или его подтвердил iPhone.
            // Полноту записи показывает iPhone.
            lines.append("Передано на iPhone")
        case .inProgress(let delivered, let total, let remainingBytes):
            let size = ByteCountFormatter.string(fromByteCount: Int64(remainingBytes), countStyle: .file)
            if !isActivated {
                lines.append("Ждёт отправки на iPhone")
                lines.append(lastError ?? "Связь с iPhone ещё не установлена")
            } else if !plan.inFlight.isEmpty {
                lines.append("Отправка на iPhone: файлов \(delivered) из \(total), осталось \(size)")
                lines.append("Большой файл движения может идти несколько минут. Запись остаётся на часах.")
                lines += errorLines
            } else {
                lines.append("Не отправлено: файлов \(delivered) из \(total), осталось \(size)")
                lines += errorLines
                lines.append("Повтор при следующем открытии приложения")
            }
        }
        if !plan.unavailable.isEmpty {
            lines.append("На часах нет файлов: " + plan.unavailable.joined(separator: ", "))
        }
        return lines
    }
}
