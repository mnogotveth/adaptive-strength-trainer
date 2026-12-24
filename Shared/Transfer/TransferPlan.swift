import Foundation

// Состояние отправки сеанса на часах и план досылки.
//
// Часы после каждой тренировки и при каждом запуске решают, какие файлы
// закрытого сеанса ещё нужно поставить в очередь системы. Решение зависит от
// четырёх вещей: что перечислено в meta.json, что уже доставлено (файл
// transfer_state.json в папке сеанса), что уже стоит в очереди и что есть на
// диске. Всё это здесь обычные значения, поэтому план проверяется самотестом.

extension Transfer {
    /// Содержимое transfer_state.json: имена доставленных файлов сеанса.
    struct SessionState: Codable, Equatable, Sendable {
        var delivered: [String]
    }

    /// Отсутствующий или испорченный файл читается как «ничего не
    /// доставлено»: повторная отправка безвредна (iPhone заменит файл тем же
    /// содержимым), а отказ читать оставил бы сеанс без отправки навсегда.
    static func decodeState(_ data: Data?) -> SessionState {
        guard let data, let state = try? JSONDecoder().decode(SessionState.self, from: data) else {
            return SessionState(delivered: [])
        }
        return state
    }

    /// Имена без повторов и по алфавиту: файл не зависит от порядка доставки
    /// и его удобно сравнивать.
    static func encodeState(_ state: SessionState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(SessionState(delivered: Set(state.delivered).sorted()))
    }

    enum SendStatus: Equatable, Sendable {
        /// Доставлены все нужные файлы.
        case delivered
        /// - remainingBytes: сумма размеров не доставленных CSV по meta.files
        ///   (meta.json не считается: его размера в meta.json нет, это около 2 КБ).
        case inProgress(deliveredFiles: Int, totalFiles: Int, remainingBytes: Int)
    }

    struct SendPlan: Equatable, Sendable {
        /// Что поставить в очередь сейчас, в порядке постановки.
        var toSend: [String]
        /// Уже в очереди системы.
        var inFlight: [String]
        /// Нужны, но на часах их нет или имя небезопасно.
        var unavailable: [String]
        var status: SendStatus
    }

    /// План досылки одного закрытого сеанса.
    ///
    /// Нужные файлы: meta.json, затем файлы из meta.files по возрастанию
    /// размера (при равном размере в порядке meta.files). Маленькие идут
    /// первыми, чтобы запись быстро появилась в списке iPhone, пока идёт
    /// большой motion.csv. Каждый нужный файл попадает ровно в одну группу:
    /// доставлен, недоступен, в очереди или «поставить сейчас».
    ///
    /// - Parameters:
    ///   - delivered: имена из transfer_state.json.
    ///   - inFlight: имена файлов этого сеанса, которые уже в очереди.
    ///   - filesOnDisk: имена файлов в папке сеанса.
    static func sendPlan(meta: Recording.Meta, delivered: Set<String>,
                         inFlight: Set<String>, filesOnDisk: Set<String>) -> SendPlan {
        // Нужные файлы без повторов. meta.json в своём списке себя не
        // перечисляет; если имя там всё же встретилось, второй раз не берём.
        var seen: Set<String> = [Recording.FileName.meta]
        var listed: [(index: Int, file: Recording.FileInfo)] = []
        for (index, file) in meta.files.enumerated() where !seen.contains(file.name) {
            seen.insert(file.name)
            listed.append((index, file))
        }
        // Порядок при равном размере задан явно, а не свойствами сортировки.
        listed.sort { ($0.file.bytes, $0.index) < ($1.file.bytes, $1.index) }
        let needed = [Recording.FileName.meta] + listed.map(\.file.name)

        var toSend: [String] = []
        var queued: [String] = []
        var unavailable: [String] = []
        var deliveredCount = 0
        for name in needed {
            if delivered.contains(name) {
                deliveredCount += 1
            } else if !isSafeName(name) {
                unavailable.append(name)
            } else if inFlight.contains(name) {
                queued.append(name)
            } else if filesOnDisk.contains(name) {
                toSend.append(name)
            } else {
                unavailable.append(name)
            }
        }
        let status: SendStatus
        // Именно «доставлены все», а не «нечего ставить»: пока motion.csv в
        // очереди, toSend пуст, но сеанс ещё не на iPhone.
        if deliveredCount == needed.count {
            status = .delivered
        } else {
            let remaining = listed
                .filter { !delivered.contains($0.file.name) }
                .reduce(0) { $0 + $1.file.bytes }
            status = .inProgress(deliveredFiles: deliveredCount, totalFiles: needed.count,
                                 remainingBytes: remaining)
        }
        return SendPlan(toSend: toSend, inFlight: queued, unavailable: unavailable, status: status)
    }

    enum FolderState: Equatable, Sendable {
        /// Нет meta.json: сеанс идёт прямо сейчас или оборван сбоем. Такие
        /// папки не отправляются: без meta.json нет списка файлов.
        case unclosed
        /// meta.json есть, но не разобрался; внутри текст ошибки.
        case unreadableMeta(String)
        case closed(SendPlan)
    }

    /// Читает meta.json, transfer_state.json и список файлов папки сеанса.
    ///
    /// - Parameter inFlight: имена файлов этой папки, которые уже в очереди.
    static func inspectFolder(_ folder: URL, inFlight: Set<String>) -> FolderState {
        let manager = FileManager.default
        let metaURL = folder.appendingPathComponent(Recording.FileName.meta)
        guard manager.fileExists(atPath: metaURL.path) else { return .unclosed }
        let meta: Recording.Meta
        do {
            meta = try Recording.decodeMeta(try Data(contentsOf: metaURL))
        } catch {
            return .unreadableMeta(String(describing: error))
        }
        let state = decodeState(try? Data(contentsOf: folder.appendingPathComponent(stateFileName)))
        let onDisk = Set(Recording.regularFiles(in: folder).keys)
        return .closed(sendPlan(meta: meta, delivered: Set(state.delivered),
                                inFlight: inFlight, filesOnDisk: onDisk))
    }

    /// Запоминает, что файл доставлен: дописывает имя в transfer_state.json.
    /// Запись атомарная (во временный файл и переименование): после сбоя файл
    /// либо прежний, либо новый, но не половина. Повтор имени файл не трогает.
    static func markDelivered(fileName: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(stateFileName)
        var state = decodeState(try? Data(contentsOf: url))
        guard !state.delivered.contains(fileName) else { return }
        state.delivered.append(fileName)
        try encodeState(state).write(to: url, options: .atomic)
    }
}
