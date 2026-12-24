import Foundation

// Подтверждение приёма от iPhone.
//
// Раньше часы узнавали о доставке только из didFinish. На первой проверке на устройствах
// файлы дошли, а отметка не появилась; причина не установлена. Поэтому iPhone сам говорит,
// какие файлы получил и какого они размера, а didFinish остаётся вторым путём.
//
// Подтверждение едет в том же applicationContext, что и задание на день: система хранит
// один словарь на всё, и каждая сторона меняет в нём только свои ключи.

extension Transfer {
    /// Папка сеанса → имя файла → размер в байтах.
    typealias Receipts = [String: [String: Int]]

    /// Договор между двумя приложениями: менять только вместе (самотест закрепляет строку).
    static let receiptsKey = "receipts"

    /// Предел наш, чтобы словарь не рос без конца: свой предел размера Apple не называет.
    static let maxReceiptFolders = 50

    // MARK: - iPhone

    /// Что лежит на диске. Нет корня: пустой словарь.
    static func receiptsOnDisk(sessionsRoot: URL) -> Receipts {
        var result: Receipts = [:]
        for name in Recording.sessionFolderNames(in: sessionsRoot) {
            let folder = sessionsRoot.appendingPathComponent(name, isDirectory: true)
            // Временный файл ещё не встал на место, принятым он не считается.
            let files = Recording.regularFiles(in: folder).filter { !$0.key.hasPrefix(incomingPrefix) }
            if !files.isEmpty { result[name] = files }
        }
        return result
    }

    /// Объединение с прошлым подтверждением: «iPhone это получил», а не «это сейчас лежит
    /// на диске». Иначе запись, удалённую на iPhone до того, как часы узнали о приёме, часы
    /// прислали бы снова. Размер с диска важнее: файл мог прийти заново.
    static func mergedReceipts(previous: Receipts, onDisk: Receipts, limit: Int = maxReceiptFolders) -> Receipts {
        let all = previous
            .merging(onDisk) { old, new in old.merging(new) { _, disk in disk } }
            .filter { !$0.value.isEmpty }
        // Имя папки начинается с даты и времени: по убыванию это от новых к старым.
        let newest = all.keys.sorted(by: >).prefix(max(0, limit))
        return Dictionary(uniqueKeysWithValues: newest.map { ($0, all[$0] ?? [:]) })
    }

    /// Новый словарь контекста: меняет только receipts и sent_at. `sent_at` нужен и здесь:
    /// файл, пришедший второй раз, значит, что о первом часы не узнали, а равный словарь
    /// система молча не передаёт.
    static func context(_ current: [String: Any], replacingReceipts receipts: Receipts, sentAt: Date) -> [String: Any] {
        current.merging([receiptsKey: receipts, sentAtKey: sentAt]) { _, new in new }
    }

    /// Новый словарь контекста: меняет только assignment и sent_at.
    static func context(_ current: [String: Any], replacingAssignment assignment: DayAssignment,
                        sentAt: Date) throws -> [String: Any] {
        current.merging(try assignmentContext(assignment, sentAt: sentAt)) { _, new in new }
    }

    // MARK: - Обе стороны

    /// nil: ключа нет (старое приложение на iPhone) или значение не того типа.
    static func parseReceipts(_ context: [String: Any]) -> Receipts? {
        context[receiptsKey] as? Receipts
    }

    // MARK: - Часы

    /// Имена нужных файлов, размер которых совпал.
    ///
    /// - Parameter metaBytes: размер meta.json на часах: сам себя он не перечисляет.
    static func confirmedFiles(meta: Recording.Meta, metaBytes: Int?, received: [String: Int]) -> Set<String> {
        var expected: [String: Int] = [:]
        // При повторе имени берётся первое вхождение, как в `sendPlan`.
        for file in meta.files where expected[file.name] == nil {
            expected[file.name] = file.bytes
        }
        expected[Recording.FileName.meta] = metaBytes
        return Set(expected.filter { received[$0.key] == $0.value }.keys)
    }

    /// Отмечает совпавшее в папках часов. Возвращает только новые отметки и текст первой
    /// ошибки записи: сбой в одной папке не мешает остальным.
    ///
    /// Отсутствие файла в подтверждении ничего не значит: отметки не снимаются, поэтому
    /// удаление записи на iPhone не запускает пересылку.
    static func applyReceipts(_ receipts: Receipts, sessionsRoot: URL) -> (confirmed: [FileTag], failure: String?) {
        var confirmed: [FileTag] = []
        var failure: String?
        // Имя папки пришло снаружи и подставляется в путь.
        for (name, received) in receipts.sorted(by: { $0.key < $1.key }) where isSafeName(name) {
            let folder = sessionsRoot.appendingPathComponent(name, isDirectory: true)
            // Нет папки, сеанс ещё идёт или meta.json не читается: сверять не с чем.
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(Recording.FileName.meta)),
                  let meta = try? Recording.decodeMeta(data) else { continue }
            let state = decodeState(try? Data(contentsOf: folder.appendingPathComponent(stateFileName)))
            let matched = confirmedFiles(meta: meta, metaBytes: data.count, received: received)
            do {
                for fileName in matched.subtracting(state.delivered).sorted() {
                    try markDelivered(fileName: fileName, in: folder)
                    confirmed.append(FileTag(folderName: name, fileName: fileName))
                }
            } catch {
                failure = failure ?? error.localizedDescription
            }
        }
        return (confirmed, failure)
    }

    /// Что сообщила система в didFinish.
    enum FinishOutcome: Equatable, Sendable {
        case delivered(FileTag)
        case failed(FileTag?, String)
        /// Успех, но подпись не разобралась: какой файл передан, неизвестно.
        case unsigned
    }

    static func finishOutcome(tag: FileTag?, errorText: String?) -> FinishOutcome {
        if let errorText { return .failed(tag, errorText) }
        return tag.map(FinishOutcome.delivered) ?? .unsigned
    }

    /// Счётчики didFinish на часах: по ним видно, не вызывает ли система делегата или
    /// вызывает без подписи. Какая из двух догадок верна, пока не установлено.
    struct FinishStats: Codable, Equatable, Sendable {
        /// Успехов с подписью.
        var signed = 0
        /// Успехов без разборчивой подписи.
        var unsigned = 0
        /// Ошибок, с подписью и без.
        var failed = 0
        /// Файлов, отмеченных по подтверждению от iPhone.
        var confirmedByPhone = 0
        var lastUnsignedReason: String?

        mutating func add(_ outcome: FinishOutcome, unsignedReason: String?) {
            switch outcome {
            case .delivered: signed += 1
            case .failed: failed += 1
            case .unsigned:
                unsigned += 1
                lastUnsignedReason = unsignedReason
            }
        }
    }
}
